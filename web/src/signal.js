// Raw ring samples -> per-minute records -> main-sleep detection.
// Pure functions and one small class. No DOM and no BLE calls.

export const MIN_MS = 60_000;

// Beat-interval (RR) cleaning. A simplified version of the artifact rules in
// Lipponen & Tarvainen (2019). See docs/METHODS.md.
export const RR_MIN_MS = 300;
export const RR_MAX_MS = 2000;
export const RR_MAX_JUMP = 0.2; // reject a beat more than 20 % away from the previous accepted beat
const RR_ACCEPT_SHIFT_AFTER = 3; // after 3 rejections in a row, accept the new rhythm
const RR_MAX_GAP_MS = 5000; // beats further apart than this do not form a successive pair
const RECENT_RR_KEEP = 121;

/** Standard Heart Rate Measurement RR values are in 1/1024 s. */
export const rrFromGattUnits = (raw) => (raw * 1000) / 1024;

/**
 * Turns live samples into one record per local minute:
 *   { t, hr (mean bpm or null), hrN, rrSq, rrN, motion (count or null) }
 * rrSq is the sum of squared successive RR differences and rrN their count, so the RMSSD
 * over any window is sqrt(sum(rrSq) / sum(rrN)). Sums stay exact when minutes are merged.
 */
export class MinuteAggregator {
  constructor() {
    this.buckets = new Map();
    this.lastRr = null;
    this.lastRrT = 0;
    this.rejectsInRow = 0;
    this.recent = [];
    this.counts = { hr: 0, rrAccepted: 0, rrRejected: 0 };
  }

  bucket(t) {
    const key = Math.floor(t / MIN_MS) * MIN_MS;
    let b = this.buckets.get(key);
    if (!b) {
      b = { t: key, hrSum: 0, hrN: 0, rrSq: 0, rrN: 0, motion: 0, motionSeen: false };
      this.buckets.set(key, b);
    }
    return b;
  }

  addHeartRate(t, bpm) {
    if (!(bpm >= 25 && bpm <= 230)) return false;
    const b = this.bucket(t);
    b.hrSum += bpm;
    b.hrN += 1;
    this.counts.hr += 1;
    return true;
  }

  addRr(t, rrMs) {
    if (!(rrMs >= RR_MIN_MS && rrMs <= RR_MAX_MS)) {
      this.counts.rrRejected += 1;
      return false;
    }
    if (this.lastRr !== null && t - this.lastRrT > RR_MAX_GAP_MS) this.lastRr = null;
    if (this.lastRr !== null && Math.abs(rrMs - this.lastRr) / this.lastRr > RR_MAX_JUMP) {
      this.counts.rrRejected += 1;
      this.rejectsInRow += 1;
      if (this.rejectsInRow < RR_ACCEPT_SHIFT_AFTER) return false;
      this.lastRr = null; // sustained change in rhythm: restart the chain at this beat
    }
    this.rejectsInRow = 0;
    if (this.lastRr !== null) {
      const d = rrMs - this.lastRr;
      const b = this.bucket(t);
      b.rrSq += d * d;
      b.rrN += 1;
    }
    this.lastRr = rrMs;
    this.lastRrT = t;
    this.counts.rrAccepted += 1;
    this.recent.push(rrMs);
    if (this.recent.length > RECENT_RR_KEEP) this.recent.shift();
    return true;
  }

  addMotion(t, count) {
    const b = this.bucket(t);
    b.motion += count;
    b.motionSeen = true;
  }

  records() {
    return [...this.buckets.values()]
      .sort((a, b) => a.t - b.t)
      .map((b) => ({
        t: b.t,
        hr: b.hrN ? b.hrSum / b.hrN : null,
        hrN: b.hrN,
        rrSq: b.rrSq,
        rrN: b.rrN,
        motion: b.motionSeen ? b.motion : null,
      }));
  }

  /** RMSSD over the last ~2 minutes of accepted beats, for the live view. */
  rollingRmssd() {
    const r = this.recent;
    if (r.length < 11) return null;
    let sq = 0;
    for (let i = 1; i < r.length; i++) {
      const d = r[i] - r[i - 1];
      sq += d * d;
    }
    return Math.sqrt(sq / (r.length - 1));
  }
}

/**
 * Finds the main overnight sleep in a window of minute records.
 *
 * Heuristic, no sleep stages: a minute is a sleep candidate when its HR is at or below 90 % of
 * the window's median HR and no motion was seen (or motion is unknown). Candidates separated by
 * up to `bridgeMin` minutes form one segment. The longest segment that is at least `minSleepMin`
 * candidate minutes and ends between wakeHours[0] and wakeHours[1] (local time) is the night.
 */
export function detectMainSleep(records, opts = {}) {
  const { minSleepMin = 180, bridgeMin = 15, wakeHours = [3, 14] } = opts;
  const withHr = records.filter((r) => r.hr != null);
  if (withHr.length < minSleepMin / 2) return null;

  const hrs = withHr.map((r) => r.hr).sort((a, b) => a - b);
  const threshold = 0.9 * hrs[hrs.length >> 1];
  const candidates = withHr.filter((r) => r.hr <= threshold && (r.motion == null || r.motion === 0));
  if (!candidates.length) return null;

  const segments = [];
  let current = [candidates[0]];
  for (let i = 1; i < candidates.length; i++) {
    const gapMin = (candidates[i].t - candidates[i - 1].t) / MIN_MS;
    if (gapMin <= bridgeMin + 1) current.push(candidates[i]);
    else {
      segments.push(current);
      current = [candidates[i]];
    }
  }
  segments.push(current);

  const best = segments
    .filter((s) => s.length >= minSleepMin)
    .filter((s) => {
      const wakeHour = new Date(s[s.length - 1].t + MIN_MS).getHours();
      return wakeHour >= wakeHours[0] && wakeHour < wakeHours[1];
    })
    .sort((a, b) => b.length - a.length)[0];
  if (!best) return null;

  const start = best[0].t;
  const end = best[best.length - 1].t + MIN_MS;
  const inBedMin = (end - start) / MIN_MS;
  const asleepMin = best.length;

  let rrSq = 0;
  let rrN = 0;
  const segHrs = [];
  for (const r of records) {
    if (r.t < start || r.t >= end) continue;
    rrSq += r.rrSq || 0;
    rrN += r.rrN || 0;
    if (r.hr != null) segHrs.push(r.hr);
  }
  segHrs.sort((a, b) => a - b);
  const k = Math.max(1, Math.round(segHrs.length * 0.1));
  const restingHr = segHrs.length ? segHrs.slice(0, k).reduce((a, b) => a + b, 0) / k : null;

  return {
    startMs: start,
    endMs: end,
    inBedMin,
    asleepMin,
    efficiency: (100 * asleepMin) / inBedMin,
    restingHr,
    hrvRmssd: rrN >= 100 ? Math.sqrt(rrSq / rrN) : null,
    rrCount: rrN,
  };
}
