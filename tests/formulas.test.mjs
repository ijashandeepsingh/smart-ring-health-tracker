import { test } from 'node:test';
import assert from 'node:assert/strict';
import * as F from '../web/src/formulas.js';

// Worked examples are from the README of majcheradam/whoop-formulas (MIT). That README rounds its
// constants, so these are checked to within one unit rather than exactly.

test('max HR and zone floors match the worked example (rest 60, max 190)', () => {
  assert.equal(F.estimateMaxHr(35), 183.5);
  assert.deepEqual(F.zoneThresholds(60, 190).map(Math.round), [112, 138, 151, 164, 177]);
});

test('zoneOf maps heart rate to zone 0..5', () => {
  const t = F.zoneThresholds(60, 190);
  assert.equal(F.zoneOf(100, t), 0);
  assert.equal(F.zoneOf(112, t), 1);
  assert.equal(F.zoneOf(160, t), 3);
  assert.equal(F.zoneOf(185, t), 5);
});

test('strain worked example: 45 min at 150 bpm (rest 60, max 190) gives 11.6', () => {
  const load = F.cardioLoad(Array(45).fill(150), 60, 190);
  assert.equal(F.strainFromLoad(load).toFixed(1), '11.6');
});

test('resting-level minutes add almost no load; harder minutes add more', () => {
  assert.ok(F.cardioLoad([60, 60, 60], 60, 190) < 1e-3);
  assert.ok(F.cardioLoad([170], 60, 190) > F.cardioLoad([130], 60, 190));
});

test('zero load gives the published floor 3.7566, and strain is capped at 21', () => {
  assert.ok(Math.abs(F.strainFromLoad(0) - 3.756623) < 1e-6);
  assert.equal(F.strainFromLoad(1e9), 21);
});

test('recovery worked examples: HRV 55 -> 80, 50 -> 67, 45 -> 54 (within 1)', () => {
  const base = { lnMed7: Math.log(50), lnMed30: Math.log(50), lnSd30: 0.15, sleepPerf: 80, consistency: 60 };
  for (const [hrv, want] of [[55, 80], [50, 67], [45, 54]]) {
    const got = F.recoveryScore({ ...base, hrv });
    assert.ok(Math.abs(got - want) < 1, `HRV ${hrv}: got ${got}, want about ${want}`);
  }
});

test('sleep performance worked example: 420 of 480 min, consistency 60, efficiency 90 gives 80 (within 1)', () => {
  const p = F.sleepPerformance({ asleepMin: 420, needMin: 480, consistency: 60, efficiency: 90 });
  assert.ok(Math.abs(p - 80) < 1, `got ${p}`);
});

test('sleep need worked example: strain 14 and 40 min debt on 20 Dec 2026 gives about 545 min', () => {
  const need = F.sleepNeed({ dayStrain: 14, debtMin: 40, onset: new Date(2026, 11, 20, 23) });
  assert.ok(Math.abs(need - 545) < 1, `got ${need}`);
});

test('sleep need drifts slightly lower over time', () => {
  const earlier = F.sleepNeed({ dayStrain: 10, onset: new Date(2025, 4, 5) });
  const later = F.sleepNeed({ dayStrain: 10, onset: new Date(2026, 4, 5) });
  assert.ok(earlier > later);
});

test('sleep debt worked example: need 480, asleep 400, performance 70 gives 40 min', () => {
  assert.equal(F.sleepDebt({ lastNeedMin: 480, lastAsleepMin: 400, lastPerformance: 70 }), 40);
});

test('sleep debt uses 9/14 after a good night (above 74 %), 1/2 otherwise, and is capped at 127.8', () => {
  assert.equal(F.sleepDebt({ lastNeedMin: 480, lastAsleepMin: 400, lastPerformance: 90 }), Math.floor((9 / 14) * 80));
  assert.equal(F.sleepDebt({ lastNeedMin: 900, lastAsleepMin: 0, lastPerformance: 10 }), 127.8);
});

test('median, stdev and sampleSd ignore non-finite values', () => {
  assert.equal(F.median([3, null, 1, NaN, 2]), 2);
  assert.equal(F.median([]), null);
  assert.equal(F.stdev([2, 4, 4, 4, 5, 5, 7, 9]), 2);
  assert.ok(Math.abs(F.sampleSd([2, 4, 4, 4, 5, 5, 7, 9]) - Math.sqrt(32 / 7)) < 1e-9);
});

test('training load: ATL reacts faster than CTL, and TSB is their difference', () => {
  const last = F.trainingLoad([0, 0, 100, 100, 100]).at(-1);
  assert.ok(last.atl > last.ctl, 'acute load should rise faster than chronic');
  assert.ok(Math.abs(last.tsb - (last.ctl - last.atl)) < 1e-12);
});
