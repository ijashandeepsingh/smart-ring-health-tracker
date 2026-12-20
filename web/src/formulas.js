// Pure metric formulas. No DOM, no I/O, so the same file runs in the browser and in Node tests.
//
// Constants and shapes are taken from majcheradam/whoop-formulas (MIT): constants.json and
// formulas.py. They were fitted to one wearer's WHOOP and Apple Watch data, so every output is an
// estimate, not WHOOP's score. See docs/METHODS.md.

export const K = Object.freeze({
  recovery: {
    intercept: 0.630701,
    hrvVs7: 2.959245,
    hrvVs7Sq: 5.13287,
    hrvVs30Sq: 3.871758,
    hrvVs30OverVar: 0.512569,
    median7BelowMedian30: -1.217057,
    logVariability: -0.62106,
    sleepPerf: 0.196624,
    sleepPerfBelow65: 0.197666,
    consistency: -0.119744,
  },
  sleepPerformance: {
    amplitude: 70.963977,
    steepness: 8.351301,
    midpoint: 0.448588,
    perConsistency: 0.191134,
    perEfficiency: 0.373415,
    offset: -33.75389,
  },
  sleepNeed: {
    baselineMin: 469.768279,
    driftPerDay: -0.008665,
    baselineDate: [2025, 4, 5], // year, month index (4 = May), day
    strainFactor: 9.570884,
    strainPower: -0.281572,
    strainExponent: 0.156237,
    debtCapMin: 127.8,
  },
  strain: {
    logFactor: 8.531223,
    loadFactor: 0.010644,
    floor: 3.756623,
    steepness: 5.991151,
    threshold: 0.31265,
    thresholdSoftness: 0.015,
    xMin: -0.29,
    xMax: 1.1,
  },
});

export const clamp = (x, lo, hi) => Math.min(hi, Math.max(lo, x));
const logistic = (x) => 1 / (1 + Math.exp(-x));
const finite = (xs) => xs.filter(Number.isFinite);

export function mean(xs) {
  const v = finite(xs);
  return v.length ? v.reduce((a, b) => a + b, 0) / v.length : null;
}

export function median(xs) {
  const v = finite(xs).sort((a, b) => a - b);
  if (!v.length) return null;
  const m = v.length >> 1;
  return v.length % 2 ? v[m] : (v[m - 1] + v[m]) / 2;
}

/** Population standard deviation. */
export function stdev(xs) {
  const v = finite(xs);
  if (v.length < 2) return 0;
  const mu = mean(v);
  return Math.sqrt(v.reduce((a, b) => a + (b - mu) ** 2, 0) / v.length);
}

/** Sample standard deviation (n - 1), as Python's statistics.stdev. */
export function sampleSd(xs) {
  const v = finite(xs);
  if (v.length < 2) return 0;
  const mu = mean(v);
  return Math.sqrt(v.reduce((a, b) => a + (b - mu) ** 2, 0) / (v.length - 1));
}

// ---- Max heart rate and zones -----------------------------------------------
/** 208 - 0.7 x age (Tanaka et al., 2001). Set a measured max in settings if you have one. */
export function estimateMaxHr(age) {
  return 208 - 0.7 * age;
}

/** Zone floors as fractions of heart-rate reserve, zones 1..5 (same edges as whoop-formulas). */
export const ZONE_FRACTIONS = [0.4, 0.6, 0.7, 0.8, 0.9];

export function zoneThresholds(restingHr, maxHr) {
  return ZONE_FRACTIONS.map((z) => restingHr + z * (maxHr - restingHr));
}

/** 0 = below zone 1, 1..5 = zone number. */
export function zoneOf(hr, thresholds) {
  let zone = 0;
  thresholds.forEach((floor, i) => {
    if (hr >= floor) zone = i + 1;
  });
  return zone;
}

// ---- Strain (0..21) ----------------------------------------------------------
/** Heart-rate-reserve intensity: 0 at resting HR, 1 at max HR. */
export function reserve(hr, restingHr, maxHr) {
  const span = maxHr - restingHr;
  return span > 0 ? (hr - restingHr) / span : 0;
}

/**
 * Cardiovascular load of one-minute heart-rate values:
 *   sum over minutes of exp(5.99 (x - 0.5)) * gate(x)
 * x is the intensity clipped to [-0.29, 1.1]; gate is a soft step centred on 0.31265, so
 * low-intensity minutes add almost nothing.
 */
export function cardioLoad(minuteHrs, restingHr, maxHr) {
  const s = K.strain;
  let load = 0;
  for (const hr of minuteHrs) {
    if (!Number.isFinite(hr)) continue;
    const x = clamp(reserve(hr, restingHr, maxHr), s.xMin, s.xMax);
    const gate = logistic(clamp((x - s.threshold) / s.thresholdSoftness, -50, 50));
    load += Math.exp(s.steepness * (x - 0.5)) * gate;
  }
  return load;
}

/** strain = floor + log_factor * ln(1 + load_factor * load), clamped to 0..21. */
export function strainFromLoad(load) {
  if (!Number.isFinite(load)) return null;
  const s = K.strain;
  return clamp(s.floor + s.logFactor * Math.log(1 + s.loadFactor * load), 0, 21);
}

// ---- Sleep -----------------------------------------------------------------
const DAY_MS = 86_400_000;

/** Whole days from the baseline date to the local date of `when`. */
function daysSinceBaseline(when) {
  const d = new Date(when);
  const [y, m, day] = K.sleepNeed.baselineDate;
  return Math.round((Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) - Date.UTC(y, m, day)) / DAY_MS);
}

/**
 * Sleep need in minutes for the night that starts at `onset`.
 * dayStrain is the strain of the cycle that just ended. napMin is minutes asleep in naps.
 */
export function sleepNeed({ dayStrain, debtMin = 0, napMin = 0, onset = new Date() }) {
  const n = K.sleepNeed;
  const s = Math.max(dayStrain, 0.1);
  const baseline = n.baselineMin + n.driftPerDay * daysSinceBaseline(onset);
  const fromStrain = n.strainFactor * Math.pow(s, n.strainPower) * Math.exp(n.strainExponent * s);
  return baseline + fromStrain + debtMin - napMin;
}

/**
 * Sleep debt in minutes, 0..127.8. Share of (need - asleep) is 9/14 after a night with performance
 * above 74 %, otherwise 1/2. Rounded down to a whole minute.
 */
export function sleepDebt({ lastNeedMin, lastAsleepMin, lastPerformance }) {
  if (!Number.isFinite(lastNeedMin) || !Number.isFinite(lastAsleepMin)) return 0;
  const share = Number.isFinite(lastPerformance) && lastPerformance > 74 ? 9 / 14 : 0.5;
  return clamp(Math.floor(share * (lastNeedMin - lastAsleepMin)), 0, K.sleepNeed.debtCapMin);
}

/** Sleep performance 0..100. consistency and efficiency are percentages. 0 or missing consistency counts as 80. */
export function sleepPerformance({ asleepMin, needMin, consistency, efficiency }) {
  const p = K.sleepPerformance;
  const share = Math.min(asleepMin / needMin, 1);
  const c = consistency || 80;
  const v =
    p.amplitude * logistic(p.steepness * (share - p.midpoint)) +
    p.perConsistency * c +
    p.perEfficiency * efficiency +
    p.offset;
  return clamp(v, 0, 100);
}

// ---- Recovery (0..100) -----------------------------------------------------
/**
 * hrv:        tonight's RMSSD, ms.
 * lnMed7:     median of ln(HRV) over the previous 7 nights.
 * lnMed30:    median of ln(HRV) over the previous 30 nights.
 * lnSd30:     sample standard deviation of ln(HRV) over the previous 30 nights.
 * sleepPerf:  tonight's sleep performance, %.
 * consistency: tonight's sleep consistency, %; 0 or missing counts as 80.
 */
export function recoveryScore({ hrv, lnMed7, lnMed30, lnSd30, sleepPerf, consistency }) {
  const r = K.recovery;
  const lnHrv = Math.log(hrv);
  const vs7 = lnHrv - lnMed7;
  const vs30 = lnHrv - lnMed30;
  const v = Math.max(lnSd30, 1e-3);
  const sleep = (sleepPerf - 75) / 10;
  const c = consistency || 80;
  const z =
    r.intercept +
    r.hrvVs7 * vs7 +
    r.hrvVs7Sq * vs7 * vs7 +
    r.hrvVs30Sq * vs30 * vs30 +
    r.hrvVs30OverVar * (vs30 / v) +
    r.median7BelowMedian30 * Math.max(vs30 - vs7, 0) +
    r.logVariability * Math.log(v / 0.15) +
    r.sleepPerf * sleep +
    r.sleepPerfBelow65 * Math.min(sleep + 1, 0) +
    r.consistency * ((c - 60) / 20);
  return clamp(100 * logistic(z), 0, 100);
}

// ---- Training load (exponentially weighted, 7-day acute and 42-day chronic) ----
/** Returns [{atl, ctl, tsb}] for each day in order. tsb = ctl - atl (same-day form). */
export function trainingLoad(dailyLoads) {
  let atl = 0;
  let ctl = 0;
  return dailyLoads.map((load) => {
    const x = Number.isFinite(load) ? load : 0;
    atl += (x - atl) * (2 / (7 + 1));
    ctl += (x - ctl) * (2 / (42 + 1));
    return { atl, ctl, tsb: ctl - atl };
  });
}
