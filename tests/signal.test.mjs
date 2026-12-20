import { test } from 'node:test';
import assert from 'node:assert/strict';
import { MinuteAggregator, detectMainSleep, MIN_MS } from '../web/src/signal.js';
import { parseHeartRateMeasurement } from '../web/src/ble.js';

const dv = (bytes) => new DataView(new Uint8Array(bytes).buffer);

test('Heart Rate Measurement: uint8 HR with one RR interval (1024 units = 1000 ms)', () => {
  const { bpm, rrMs } = parseHeartRateMeasurement(dv([0x10, 60, 0x00, 0x04]));
  assert.equal(bpm, 60);
  assert.deepEqual(rrMs, [1000]);
});

test('Heart Rate Measurement: uint16 HR flag and no RR present', () => {
  const { bpm, rrMs } = parseHeartRateMeasurement(dv([0x01, 180, 0x00]));
  assert.equal(bpm, 180);
  assert.deepEqual(rrMs, []);
});

test('Heart Rate Measurement: energy field is skipped before RR values', () => {
  // flags 0x18 = energy + RR; energy uint16 = 0x0102 skipped; RR 512 units = 500 ms
  const { bpm, rrMs } = parseHeartRateMeasurement(dv([0x18, 75, 0x02, 0x01, 0x00, 0x02]));
  assert.equal(bpm, 75);
  assert.deepEqual(rrMs, [500]);
});

test('aggregator: RMSSD sums are exact (diffs 20 and -30 -> rrSq 1300, rrN 2)', () => {
  const agg = new MinuteAggregator();
  assert.equal(agg.addRr(1000, 800), true);
  assert.equal(agg.addRr(2000, 820), true);
  assert.equal(agg.addRr(3000, 790), true);
  const [rec] = agg.records();
  assert.equal(rec.rrSq, 1300);
  assert.equal(rec.rrN, 2);
  assert.equal(agg.rollingRmssd(), null, 'rolling RMSSD needs at least 11 beats');
});

test('aggregator: rolling RMSSD of an alternating 800/820 ms rhythm is 20 ms', () => {
  const agg = new MinuteAggregator();
  for (let i = 0; i < 12; i++) agg.addRr(1000 + i * 1000, i % 2 ? 820 : 800);
  assert.ok(Math.abs(agg.rollingRmssd() - 20) < 1e-9, `got ${agg.rollingRmssd()}`);
});

test('aggregator: out-of-range and sudden-jump beats are rejected', () => {
  const agg = new MinuteAggregator();
  agg.addRr(1000, 800);
  assert.equal(agg.addRr(2000, 250), false, 'below 300 ms');
  assert.equal(agg.addRr(3000, 2500), false, 'above 2000 ms');
  assert.equal(agg.addRr(4000, 1200), false, '50 % jump from 800 ms');
  assert.equal(agg.counts.rrRejected, 3);
});

test('aggregator: a sustained rhythm change is accepted after three rejections', () => {
  const agg = new MinuteAggregator();
  agg.addRr(1000, 800);
  assert.equal(agg.addRr(2000, 1300), false);
  assert.equal(agg.addRr(3000, 1310), false);
  assert.equal(agg.addRr(4000, 1305), true, 'third beat at the new rate restarts the chain');
});

test('aggregator: heart rate is averaged per minute and minutes are keyed by floor', () => {
  const agg = new MinuteAggregator();
  agg.addHeartRate(5 * MIN_MS + 1000, 60);
  agg.addHeartRate(5 * MIN_MS + 30000, 70);
  agg.addHeartRate(6 * MIN_MS + 1, 90);
  const recs = agg.records();
  assert.equal(recs.length, 2);
  assert.equal(recs[0].t, 5 * MIN_MS);
  assert.equal(recs[0].hr, 65);
  assert.equal(recs[1].hr, 90);
});

// Builds one record per minute from `from` to `to` with the given HR, motion and RMSSD.
function minuteRange(from, to, { hr, motion, rmssd }) {
  const out = [];
  for (let t = from; t < to; t += MIN_MS) {
    const rrN = 60;
    out.push({
      t,
      hr,
      hrN: 60,
      rrSq: rmssd == null ? 0 : rrN * rmssd * rmssd,
      rrN: rmssd == null ? 0 : rrN,
      motion,
    });
  }
  return out;
}

test('sleep detection finds a 23:00-07:00 night and its RMSSD and resting HR', () => {
  const at = (h, m = 0) => new Date(2026, 11, 19, h, m).getTime(); // 19 Dec 2026, local
  const records = [
    ...minuteRange(at(16), at(23), { hr: 75, motion: 1, rmssd: null }),
    ...minuteRange(at(23), at(31, 0), { hr: 55, motion: 0, rmssd: 50 }), // 23:00 to 07:00 next day
    ...minuteRange(at(31, 0), at(38), { hr: 75, motion: 2, rmssd: null }), // 07:00 to 14:00
  ];
  const s = detectMainSleep(records);
  assert.ok(s, 'sleep should be found');
  assert.equal(new Date(s.startMs).getHours(), 23);
  assert.equal(new Date(s.endMs).getHours(), 7);
  assert.equal(s.asleepMin, 480);
  assert.equal(s.efficiency, 100);
  assert.equal(s.restingHr, 55);
  assert.ok(Math.abs(s.hrvRmssd - 50) < 1e-6, `rmssd ${s.hrvRmssd}`);
});

test('sleep detection returns null when there is too little data', () => {
  const at = (h) => new Date(2026, 11, 19, h, 0).getTime();
  assert.equal(detectMainSleep(minuteRange(at(1), at(1) + 30 * MIN_MS, { hr: 55, motion: 0, rmssd: null })), null);
});
