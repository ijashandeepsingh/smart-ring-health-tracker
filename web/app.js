import { computeDays, DEFAULT_SETTINGS } from './src/pipeline.js';
import { MinuteAggregator } from './src/signal.js';
import * as store from './src/store.js';
import { generateMinutes, startLiveSimulator } from './src/simulator.js';
import { connectStandardHeartRate, isSupported } from './src/ble.js';

const $ = (id) => document.getElementById(id);
const state = {
  settings: { ...DEFAULT_SETTINGS },
  result: { days: [], maxHr: null },
  ring: null,
  agg: null,
  flushTimer: null,
  flushing: false,
  logLines: [],
};

const fmt = {
  score: (v) => (v == null ? '–' : String(Math.round(v))),
  hm: (min) => (min == null ? '–' : `${Math.floor(min / 60)}h ${String(Math.round(min % 60)).padStart(2, '0')}m`),
  time: (ms) => new Date(ms).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }),
};

function log(message) {
  const stamp = new Date().toLocaleTimeString();
  state.logLines.unshift(`${stamp}  ${message}`);
  state.logLines.length = Math.min(state.logLines.length, 80);
  $('log').textContent = state.logLines.join('\n');
}

// ---- Rendering ---------------------------------------------------------------

function render() {
  const { days, maxHr } = state.result;
  const withData = days.filter((d) => d.hasData);
  const today = withData.at(-1);
  const lastSleepDay = [...days].reverse().find((d) => d.sleep);

  $('today-date').textContent = today ? today.date : '';
  // Recovery belongs to the morning, so show the latest night's value even if today has no sleep yet.
  $('recovery').textContent = fmt.score(lastSleepDay?.recovery);
  $('recovery-status').textContent = !lastSleepDay
    ? ''
    : lastSleepDay.recoveryStatus === 'ok'
      ? `from the night ending ${lastSleepDay.date}`
      : lastSleepDay.recoveryStatus;
  $('strain').textContent = today?.strain == null ? '–' : today.strain.toFixed(1);
  $('perf').textContent = fmt.score(lastSleepDay?.sleep?.performance);
  $('asleep').textContent = fmt.hm(lastSleepDay?.sleep?.asleepMin);
  $('need').textContent = lastSleepDay?.sleep ? `need ${fmt.hm(lastSleepDay.sleep.needMin)}` : '';
  $('hrv').textContent = fmt.score(lastSleepDay?.hrv);
  $('rhr').textContent = fmt.score(lastSleepDay?.restingHr);

  const zones = today?.zoneMinutes ?? [0, 0, 0, 0, 0];
  const zMax = Math.max(1, ...zones);
  $('zones').innerHTML = zones
    .map(
      (m, i) => `<div class="zone"><span>Z${i + 1}</span>
        <div class="bar"><i style="width:${(100 * m) / zMax}%"></i></div><b>${m}</b></div>`,
    )
    .join('');

  const sleepDay = lastSleepDay;
  $('sleep-detail').innerHTML = sleepDay?.sleep
    ? [
        ['Night', sleepDay.date],
        ['Fell asleep', fmt.time(sleepDay.sleep.startMs)],
        ['Woke', fmt.time(sleepDay.sleep.endMs)],
        ['Time in bed', fmt.hm(sleepDay.sleep.inBedMin)],
        ['Asleep', fmt.hm(sleepDay.sleep.asleepMin)],
        ['Efficiency', `${Math.round(sleepDay.sleep.efficiency)} %`],
        ['Sleep need', fmt.hm(sleepDay.sleep.needMin)],
        ['Sleep debt carried in', fmt.hm(sleepDay.sleep.debtMin)],
        ['Consistency', `${Math.round(sleepDay.sleep.consistency)} %`],
        ['Performance', `${fmt.score(sleepDay.sleep.performance)} %`],
        ['HRV (RMSSD)', sleepDay.hrv == null ? '–' : `${Math.round(sleepDay.hrv)} ms`],
      ]
        .map(([k, v]) => `<div class="row-kv"><dt>${k}</dt><dd>${v}</dd></div>`)
        .join('')
    : '<p class="muted">No sleep detected yet.</p>';

  const last14 = days.slice(-14).reverse();
  $('trend').innerHTML = last14
    .map((d) => {
      const rec = d.recovery == null ? 0 : d.recovery;
      const str = d.strain == null ? 0 : (100 * d.strain) / 21;
      return `<div class="trend-row">
        <span class="d">${d.date.slice(5)}</span>
        <div class="stack">
          <div class="bar rec"><i style="width:${rec}%"></i></div>
          <div class="bar str"><i style="width:${str}%"></i></div>
        </div>
        <span class="v">${fmt.score(d.recovery)} · ${d.strain == null ? '–' : d.strain.toFixed(1)}</span>
      </div>`;
    })
    .join('');
  const tl = days.at(-1);
  $('tl').textContent =
    tl && tl.atl != null
      ? `today: ATL ${Math.round(tl.atl)}, CTL ${Math.round(tl.ctl)}, TSB ${Math.round(tl.tsb)}`
      : '';

  const minutesCount = days.reduce((n, d) => n + (d.hasData ? 1 : 0), 0);
  $('counts').textContent = `${minutesCount} days with data · max HR ${maxHr} bpm`;
}

async function refresh() {
  const minutes = await store.getAllMinutes();
  state.result = computeDays(minutes, state.settings);
  render();
}

// ---- Ring connection --------------------------------------------------------

function setRingButtons(connected) {
  $('btn-connect').disabled = connected;
  $('btn-sim').disabled = connected;
  $('btn-stop').disabled = !connected;
}

function onSample({ t, bpm, rrMs }) {
  if (!state.agg) return;
  if (bpm) {
    state.agg.addHeartRate(t, bpm);
    $('live-hr').textContent = String(bpm);
  }
  for (const rr of rrMs ?? []) state.agg.addRr(t, rr);
  $('live-beats').textContent = String(state.agg.counts.hr);
  const r = state.agg.rollingRmssd();
  $('live-rmssd').textContent = r == null ? '–' : `${Math.round(r)} ms`;
}

async function flush() {
  if (!state.agg || state.flushing) return;
  state.flushing = true;
  try {
    await store.putMinutes(state.agg.records());
    await refresh();
  } catch (err) {
    log(`Save failed: ${err.message}`);
  } finally {
    state.flushing = false;
  }
}

async function stopRing() {
  if (state.ring) {
    state.ring.stop();
    state.ring = null;
  }
  clearInterval(state.flushTimer);
  state.flushTimer = null;
  await flush();
  state.agg = null;
  setRingButtons(false);
  log('Stopped.');
}

async function startRing(mode) {
  if (state.ring || state.agg) await stopRing();
  state.agg = new MinuteAggregator();
  setRingButtons(true);
  try {
    if (mode === 'sim') {
      log('Simulated ring started (fake beats, not your ring).');
      const stop = startLiveSimulator((s) => onSample({ t: s.t, bpm: s.bpm, rrMs: [s.rrMs] }));
      state.ring = { stop };
    } else {
      const conn = await connectStandardHeartRate({
        onSample,
        onStatus: (msg) => log(msg),
        onDisconnect: () => {
          log('Ring disconnected. Saving what was received.');
          stopRing();
        },
      });
      state.ring = conn;
      log('Connected. Streaming heart rate and RR intervals.');
    }
    state.flushTimer = setInterval(flush, 10_000);
  } catch (err) {
    log(`Could not connect: ${err.message}`);
    state.agg = null;
    state.ring = null;
    setRingButtons(false);
  }
}

// ---- Data actions -----------------------------------------------------------

async function loadDemo() {
  if (!confirm('Replace all stored data with 21 days of synthetic demo data?')) return;
  await store.clearMinutes();
  await store.putMinutes(generateMinutes({ days: 21, seed: 7 }));
  await store.setKv('demo', true);
  $('banner').hidden = false;
  log('Demo data loaded.');
  await refresh();
}

async function eraseAll() {
  if (!confirm('Erase every stored minute, setting and demo flag? This cannot be undone.')) return;
  await store.clearMinutes();
  await store.clearKv();
  state.settings = { ...DEFAULT_SETTINGS };
  $('banner').hidden = true;
  $('age').value = state.settings.age;
  $('maxhr').value = '';
  log('All data erased.');
  await refresh();
}

async function exportJson() {
  const minutes = await store.getAllMinutes();
  const payload = {
    format: 'ring-health',
    version: 1,
    exportedAt: new Date().toISOString(),
    settings: state.settings,
    minutes,
  };
  const blob = new Blob([JSON.stringify(payload)], { type: 'application/json' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = `ring-health-${new Date().toISOString().slice(0, 10)}.json`;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 5000);
  log(`Exported ${minutes.length} minutes.`);
}

async function importJson(file) {
  const data = JSON.parse(await file.text());
  if (data.format !== 'ring-health' || !Array.isArray(data.minutes)) {
    throw new Error('Not a Ring Health export file.');
  }
  await store.putMinutes(data.minutes);
  if (data.settings) await saveSettings({ ...state.settings, ...data.settings });
  log(`Imported ${data.minutes.length} minutes.`);
  await refresh();
}

async function saveSettings(next) {
  state.settings = next;
  await store.setKv('settings', next);
  $('age').value = next.age;
  $('maxhr').value = next.maxHr ?? '';
  await refresh();
}

// ---- Wiring -----------------------------------------------------------------

async function init() {
  const saved = (await store.getKv('settings')) ?? {};
  state.settings = { ...DEFAULT_SETTINGS, ...saved };
  $('age').value = state.settings.age;
  $('maxhr').value = state.settings.maxHr ?? '';
  $('banner').hidden = !(await store.getKv('demo'));
  $('support').textContent = isSupported()
    ? 'Web Bluetooth is available here.'
    : 'Web Bluetooth is not available in this browser. On iPhone, open this page in Bluefy. You can still use the simulator.';

  $('btn-connect').addEventListener('click', () => startRing('ring'));
  $('btn-sim').addEventListener('click', () => startRing('sim'));
  $('btn-stop').addEventListener('click', () => stopRing());
  $('btn-demo').addEventListener('click', () => loadDemo());
  $('btn-export').addEventListener('click', () => exportJson());
  $('btn-clear').addEventListener('click', () => eraseAll());
  $('file').addEventListener('change', (e) => {
    const file = e.target.files?.[0];
    if (file) importJson(file).catch((err) => log(`Import failed: ${err.message}`));
    e.target.value = '';
  });
  $('age').addEventListener('change', (e) => {
    const age = Number(e.target.value);
    if (age >= 10 && age <= 100) saveSettings({ ...state.settings, age });
  });
  $('maxhr').addEventListener('change', (e) => {
    const v = e.target.value.trim();
    const maxHr = v === '' ? null : Number(v);
    saveSettings({ ...state.settings, maxHr: maxHr && maxHr >= 100 && maxHr <= 230 ? maxHr : null });
  });

  setRingButtons(false);
  log('Ready.');
  await refresh();
}

init().catch((err) => {
  document.body.insertAdjacentHTML('afterbegin', `<p class="banner">Startup failed: ${err.message}</p>`);
});
