// Per-minute records -> daily summaries (strain, sleep, HRV, recovery, training load).
// A day is a local calendar day. A night belongs to the day it ends on (the morning).
import * as F from './formulas.js';
import { detectMainSleep } from './signal.js';

const HOUR_MS = 3_600_000;

export const DEFAULT_SETTINGS = { age: 35, maxHr: null };

const SLEEP_WINDOW_BEFORE_H = 8; // look from 16:00 the evening before
const SLEEP_WINDOW_AFTER_H = 14; // up to 14:00 on the day
const BASELINE_NIGHTS = 28; // resting HR baseline: mean of the previous 28 nights
const CONSISTENCY_PRIOR_NIGHTS = 3; // consistency compares tonight with the 3 nights before (4 in total)
const RECOVERY_MIN_HRV_NIGHTS = 10; // whoop-formulas: recovery needs at least 10 earlier nights
const FALLBACK_RHR = 60;
const FALLBACK_PREV_STRAIN = 8;
const FALLBACK_CONSISTENCY = 80;

export function localMidnight(ms) {
  const d = new Date(ms);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

export function nextLocalMidnight(ms) {
  const d = new Date(ms);
  d.setDate(d.getDate() + 1);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

export function localDateKey(ms) {
  const d = new Date(ms);
  const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}

/** Records with from <= t < to. `sorted` must be sorted by t. */
function slice(sorted, from, to) {
  let lo = 0;
  let hi = sorted.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (sorted[mid].t < from) lo = mid + 1;
    else hi = mid;
  }
  const out = [];
  for (let i = lo; i < sorted.length && sorted[i].t < to; i++) out.push(sorted[i]);
  return out;
}

/** Minutes after 18:00 local, so sleep onsets across midnight sort together. */
function minutesSince18(ms) {
  const d = new Date(ms);
  return (d.getHours() * 60 + d.getMinutes() - 18 * 60 + 1440) % 1440;
}

/**
 * Approximate sleep consistency (0..100): 100 minus a third of the spread of bedtimes over the
 * last four nights. whoop-formulas takes consistency as an input and does not define it, so this
 * formula is ours. Falls back to 80 with fewer than three nights, as whoop-formulas does.
 */
function onsetConsistency(startMs, history) {
  const onsets = history
    .slice(-CONSISTENCY_PRIOR_NIGHTS)
    .map((h) => h.sleep?.startMs)
    .filter(Number.isFinite);
  onsets.push(startMs);
  if (onsets.length < 3) return FALLBACK_CONSISTENCY;
  return F.clamp(100 - F.stdev(onsets.map(minutesSince18)) / 3, 0, 100);
}

function summarizeDay(dayStart, sorted, maxHr, history) {
  const dayRecs = slice(sorted, dayStart, nextLocalMidnight(dayStart));
  const nightRecs = slice(
    sorted,
    dayStart - SLEEP_WINDOW_BEFORE_H * HOUR_MS,
    dayStart + SLEEP_WINDOW_AFTER_H * HOUR_MS,
  );
  const prev = history[history.length - 1];

  // Strain, against the resting-HR baseline of the previous 28 nights
  const restingBaseline = F.mean(history.slice(-BASELINE_NIGHTS).map((h) => h.restingHr)) ?? FALLBACK_RHR;
  const hrs = dayRecs.filter((r) => r.hr != null).map((r) => r.hr);
  const load = hrs.length ? F.cardioLoad(hrs, restingBaseline, maxHr) : null;
  const strain = load == null ? null : F.strainFromLoad(load);

  // Heart-rate zones (minutes per zone 1..5)
  const thresholds = F.zoneThresholds(restingBaseline, maxHr);
  const zoneMinutes = [0, 0, 0, 0, 0];
  for (const h of hrs) {
    const z = F.zoneOf(h, thresholds);
    if (z > 0) zoneMinutes[z - 1] += 1;
  }

  // Sleep, HRV and recovery
  const found = detectMainSleep(nightRecs);
  let sleep = null;
  let hrv = null;
  let recovery = null;
  let recoveryStatus = 'no sleep detected';

  if (found) {
    const debtMin = F.sleepDebt({
      lastNeedMin: prev?.sleep?.needMin,
      lastAsleepMin: prev?.sleep?.asleepMin,
      lastPerformance: prev?.sleep?.performance,
    });
    const needMin = F.sleepNeed({
      dayStrain: prev?.strain ?? FALLBACK_PREV_STRAIN,
      debtMin,
      onset: found.startMs,
    });
    const consistency = onsetConsistency(found.startMs, history);
    const performance = F.sleepPerformance({
      asleepMin: found.asleepMin,
      needMin,
      consistency,
      efficiency: found.efficiency,
    });
    sleep = {
      startMs: found.startMs,
      endMs: found.endMs,
      inBedMin: found.inBedMin,
      asleepMin: found.asleepMin,
      efficiency: found.efficiency,
      needMin,
      debtMin,
      consistency,
      performance,
    };
    hrv = found.hrvRmssd;

    if (hrv == null) {
      recoveryStatus = 'no HRV in sleep';
    } else {
      const pastHrv = history.map((h) => h.hrv).filter(Number.isFinite);
      if (pastHrv.length < RECOVERY_MIN_HRV_NIGHTS) {
        recoveryStatus = `calibrating (${pastHrv.length} of ${RECOVERY_MIN_HRV_NIGHTS} nights)`;
      } else {
        const lnPast = pastHrv.map((x) => Math.log(x));
        recovery = F.recoveryScore({
          hrv,
          lnMed7: F.median(lnPast.slice(-7)),
          lnMed30: F.median(lnPast.slice(-30)),
          lnSd30: F.sampleSd(lnPast.slice(-30)),
          sleepPerf: performance,
          consistency,
        });
        recoveryStatus = 'ok';
      }
    }
  }

  return {
    date: localDateKey(dayStart),
    dayStartMs: dayStart,
    hasData: dayRecs.length > 0,
    restingHr: found?.restingHr ?? null,
    load,
    strain,
    zoneMinutes,
    sleep,
    hrv,
    recovery,
    recoveryStatus,
  };
}

/**
 * One summary per local day from the first to the last minute in `minutes`.
 * Pure: the same minutes and settings always give the same result, so the whole history is
 * rebuilt from raw minutes on every change.
 */
export function computeDays(minutes, settings = {}) {
  const age = settings.age ?? DEFAULT_SETTINGS.age;
  const maxHr = settings.maxHr ?? Math.round(F.estimateMaxHr(age));
  if (!minutes.length) return { days: [], maxHr };

  const sorted = [...minutes].sort((a, b) => a.t - b.t);
  const last = sorted[sorted.length - 1].t;
  const days = [];
  for (let s = localMidnight(sorted[0].t); s <= last; s = nextLocalMidnight(s)) {
    days.push(summarizeDay(s, sorted, maxHr, days));
  }

  const tl = F.trainingLoad(days.map((d) => d.load));
  days.forEach((d, i) => Object.assign(d, { atl: tl[i].atl, ctl: tl[i].ctl, tsb: tl[i].tsb }));
  return { days, maxHr };
}
