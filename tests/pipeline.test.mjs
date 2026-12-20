import { test } from 'node:test';
import assert from 'node:assert/strict';
import { computeDays } from '../web/src/pipeline.js';
import { generateMinutes } from '../web/src/simulator.js';

const END = new Date(2026, 11, 20, 12, 0).getTime(); // 20 Dec 2026, noon local
const minutes = generateMinutes({ days: 21, seed: 7, endMs: END });

test('simulator is deterministic for a given seed', () => {
  const again = generateMinutes({ days: 21, seed: 7, endMs: END });
  assert.equal(again.length, minutes.length);
  assert.deepEqual(again.slice(0, 50), minutes.slice(0, 50));
});

test('pipeline produces one summary per local day, covering the whole range', () => {
  const { days } = computeDays(minutes, { age: 35 });
  assert.equal(days.length, 21);
  assert.equal(days.at(-1).date, '2026-12-20');
});

test('sleep is detected on nearly every simulated night, with plausible durations', () => {
  // The first day is partial: the simulated data starts at its midnight, so its night is cut short.
  const { days } = computeDays(minutes, { age: 35 });
  const nights = days.slice(1).filter((d) => d.sleep);
  assert.ok(nights.length >= 18, `only ${nights.length} nights detected`);
  for (const d of nights) {
    // Simulated nights are 300-540 min with 2 % of minutes dropped, so allow a little under 300.
    assert.ok(d.sleep.asleepMin >= 240 && d.sleep.asleepMin <= 560, `${d.date}: ${d.sleep.asleepMin} min`);
    assert.ok(d.sleep.efficiency > 0 && d.sleep.efficiency <= 100, `${d.date}: efficiency`);
    assert.ok(d.sleep.performance >= 0 && d.sleep.performance <= 100, `${d.date}: performance`);
  }
});

test('strain stays on the 0..21 scale and is present on days with heart-rate data', () => {
  const { days } = computeDays(minutes, { age: 35 });
  for (const d of days) {
    if (d.strain == null) continue;
    assert.ok(d.strain >= 0 && d.strain <= 21, `${d.date}: strain ${d.strain}`);
  }
  assert.ok(days.some((d) => d.strain > 3.76), 'at least one day should show load above the intercept');
});

test('recovery is calibrating until 10 nights of HRV exist, then scores 0..100', () => {
  const { days } = computeDays(minutes, { age: 35 });
  const early = days.slice(1, 6).filter((d) => d.sleep);
  assert.ok(early.length > 0);
  for (const d of early) assert.equal(d.recovery, null, `${d.date} should still be calibrating`);
  const scored = days.filter((d) => d.recovery != null);
  assert.ok(scored.length >= 5, `only ${scored.length} scored days`);
  for (const d of scored) assert.ok(d.recovery >= 0 && d.recovery <= 100, `${d.date}: recovery ${d.recovery}`);
});

test('the same minutes and settings always give the same summaries', () => {
  const a = computeDays(minutes, { age: 35 });
  const b = computeDays(minutes, { age: 35 });
  assert.equal(JSON.stringify(a), JSON.stringify(b));
});

test('a changed max HR override changes strain', () => {
  const normal = computeDays(minutes, { age: 35 }).days.map((d) => d.strain);
  const lower = computeDays(minutes, { age: 35, maxHr: 160 }).days.map((d) => d.strain);
  assert.notEqual(JSON.stringify(normal), JSON.stringify(lower));
});

test('empty input gives no days', () => {
  assert.deepEqual(computeDays([], { age: 35 }).days, []);
});
