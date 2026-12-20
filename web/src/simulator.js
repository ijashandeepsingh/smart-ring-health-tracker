// Synthetic data for testing the analytics and UI without a ring.
// Not physiology: values are plausible-looking random draws, seeded so runs repeat.
import { MIN_MS } from './signal.js';
import { localMidnight } from './pipeline.js';

const HOUR_MS = 3_600_000;

export function mulberry32(seed) {
  let a = seed >>> 0;
  return function next() {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/**
 * One record per minute, in the same shape the live aggregator produces.
 * Covers `days` local days ending at endMs.
 */
export function generateMinutes({ days = 21, seed = 7, endMs = Date.now() } = {}) {
  const rnd = mulberry32(seed);
  const between = (lo, hi) => lo + (hi - lo) * rnd();
  const gauss = () => Math.sqrt(-2 * Math.log(rnd() || 1e-9)) * Math.cos(2 * Math.PI * rnd());

  const today = localMidnight(endMs);
  const midnight = (offsetDays) => {
    const d = new Date(today);
    d.setDate(d.getDate() + offsetDays);
    d.setHours(0, 0, 0, 0);
    return d.getTime();
  };
  const firstOffset = -(days - 1);
  // starts[j] is local midnight of offset (firstOffset - 1 + j); starts[1] is the first simulated day.
  const starts = [];
  for (let k = firstOffset - 1; k <= 1; k++) starts.push(midnight(k));

  const nights = [];
  for (let j = 0; j <= days; j++) {
    const onset = starts[j] + (23 * 60 + between(-30, 60)) * MIN_MS;
    const durMin = Math.min(540, Math.max(360, 450 + 35 * gauss()));
    nights.push({
      onset,
      wake: onset + durMin * MIN_MS,
      baseHr: between(50, 58),
      rmssd: between(42, 80),
    });
  }

  const plans = new Map();
  const planOf = (idx) => {
    if (!plans.has(idx)) {
      plans.set(idx, {
        has: rnd() < 0.7,
        start: starts[idx] + between(17, 19.5) * HOUR_MS,
        lenMin: between(35, 70),
      });
    }
    return plans.get(idx);
  };

  const out = [];
  let nightPtr = 0;
  let dayIdx = 1;
  for (let t = starts[1]; t < endMs; t += MIN_MS) {
    while (dayIdx + 1 < starts.length && t >= starts[dayIdx + 1]) dayIdx++;
    while (nightPtr < nights.length && t >= nights[nightPtr].wake) nightPtr++;
    const night = nights[nightPtr];
    const asleep = Boolean(night) && t >= night.onset && t < night.wake;

    if (rnd() < 0.02) continue; // watch off or dropped samples

    let hr;
    let motion;
    let rrR;
    if (asleep) {
      const phase = (t - night.onset) / MIN_MS;
      hr = night.baseHr + 4 * Math.sin((2 * Math.PI * phase) / 90) + 1.2 * gauss();
      motion = rnd() < 0.04 ? 1 : 0;
      rrR = night.rmssd;
    } else {
      const plan = planOf(dayIdx);
      const inWorkout = plan.has && t >= plan.start && t < plan.start + plan.lenMin * MIN_MS;
      if (inWorkout) {
        hr = between(125, 160);
        motion = 6 + Math.floor(rnd() * 10);
        rrR = 30;
      } else if (rnd() < 0.25) {
        hr = between(92, 115);
        motion = 2 + Math.floor(rnd() * 8);
        rrR = 35;
      } else {
        hr = between(64, 80);
        motion = rnd() < 0.2 ? 0 : 1 + Math.floor(rnd() * 3);
        rrR = 40;
      }
    }

    const rrN = Math.max(1, Math.round(hr) - 1);
    const rrSq = rrN * rrR * rrR * (0.85 + 0.3 * rnd());
    out.push({
      t,
      hr: Math.round(hr * 10) / 10,
      hrN: 60,
      rrSq: Math.round(rrSq),
      rrN,
      motion,
    });
  }
  return out;
}

/**
 * Emits fake beats in real time: { t, bpm, rrMs }. Returns a stop function.
 * Used to test the live path (aggregator, store, UI) without a ring.
 */
export function startLiveSimulator(onBeat, { seed = 11 } = {}) {
  const rnd = mulberry32(seed);
  let hr = 72;
  let stopped = false;
  let timer = null;
  const beat = () => {
    if (stopped) return;
    hr = Math.min(150, Math.max(55, hr + (rnd() - 0.5) * 3));
    const rrMs = (60000 / hr) * (1 + (rnd() - 0.5) * 0.06);
    onBeat({ t: Date.now(), bpm: Math.round(hr), rrMs });
    timer = setTimeout(beat, rrMs);
  };
  beat();
  return () => {
    stopped = true;
    clearTimeout(timer);
  };
}

