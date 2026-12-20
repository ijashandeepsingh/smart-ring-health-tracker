# smart-ring-health-tracker

A local-first, WHOOP-style analytics app for a Bluetooth smart ring. Everything runs on your own device: no account, no cloud, no subscription.

Target device: ANKO 43721191 (MAC 02:0E:50:10:02:5D), currently paired through the JRing app. The name the ring advertises over Bluetooth is not confirmed yet; step 1 of docs/PROTOCOL_CAPTURE.md finds it.

## Status, read this first

| Part | State |
| --- | --- |
| Analytics engine (strain, recovery, sleep, HRV, zones, training load) | Built and tested here: 31 unit tests, including the worked examples from the upstream repo |
| Web UI, storage, export/import, simulator | Built and checked in headless Chromium (no JavaScript errors) |
| Talking to your ring | **Not done.** The ring's protocol is unknown to me. The app connects only if the ring exposes the standard Heart Rate service (0x180D). Otherwise see `docs/PROTOCOL_CAPTURE.md` |
| Running on your iPhone | **Not tested.** I have no iPhone, ring or Mac from this environment |
| Overnight background sync | Unknown for the web version. Likely needs the native app (see below) |

## Run it

Needs Node 18 or newer. There are no npm dependencies.

```bash
npm test          # 31 tests: formulas, signal processing, pipeline
npm run serve     # http://localhost:8080
```

Open the page in desktop Chrome or Edge. Click **Load 21-day demo** (synthetic data) and **Simulate ring** to see the whole flow without hardware. The demo data is random and not calibrated, so its numbers mean nothing about you.

## Use it on iPhone without an Apple developer account

Safari on iOS has no Web Bluetooth. Two options:

### Option A: web app in Bluefy (no Mac needed, but unverified)

[Bluefy](https://apps.apple.com/app/id1492822055) is a free iOS browser that provides Web Bluetooth. Web Bluetooth only works on `https://` pages or `http://localhost`, so serve over HTTPS on your local network:

```bash
# on the machine running the app; replace the IP with your Mac's LAN address
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout key.pem -out cert.pem \
  -subj "/CN=ring-health" -addext "subjectAltName=IP:192.168.1.50"
TLS_CERT=cert.pem TLS_KEY=key.pem PORT=8443 npm run serve
```

Then open `https://192.168.1.50:8443` in Bluefy. Two things are unverified:

- Your iPhone must trust the self-signed certificate. You may need to install `cert.pem` as a profile and enable full trust for it in Settings. If Bluefy refuses it, use Option B.
- iOS usually suspends background web pages, which would drop the BLE link when the screen locks. That kills overnight sleep tracking. Test it before relying on it.

### Option B: native SwiftUI app (needs a Mac and Xcode)

With a free Apple ID, Xcode can install an app on your own iPhone. Free-account apps expire after 7 days and need re-signing. `praveetgupta/openstrain` (MIT) documents this exact route for a WHOOP strap. Use it as a setup reference only. Background Bluetooth is what makes overnight sync work, so this is the route I'd expect to need for sleep tracking. The SwiftUI source is in `ios/` (see `ios/README.md`). It passes its logic tests on Linux, but it has not been built in Xcode yet, because this environment has no Mac.

### Two practical points

- **Only one phone usually connects to these rings.** Fully close JRing (swipe it away in the app switcher) before connecting anything else.
- **iPhone hides MAC addresses.** CoreBluetooth identifies a ring by its advertised name and a per-phone UUID, not 02:0E:50:10:02:5D. The app therefore matches on name and services, not on the MAC.

## What it computes

| Metric | Based on | Status |
| --- | --- | --- |
| Strain (0 to 21) | Heart rate per minute against your resting baseline | Implemented: upstream formula, fitted to one wearer |
| Recovery (0 to 100) | Nightly RMSSD, sleep performance, sleep consistency | Implemented. Shows "calibrating" until 10 nights of HRV exist |
| Sleep performance | Asleep time against need, consistency, efficiency | Implemented |
| Sleep need and debt | Day strain, previous night's debt | Implemented. See the caveat in `docs/METHODS.md` |
| Sleep window, efficiency | Heart rate and motion heuristic | Implemented as an estimate. No sleep stages |
| Nightly HRV (RMSSD) | Beat-to-beat intervals | Implemented, but needs RR data from the ring |
| Heart-rate zones | Resting baseline and max HR | Implemented |
| Training load (ATL, CTL, TSB) | Daily strain load | Implemented |
| Sleep stages, respiratory rate, SpO2, skin temperature, steps, calories, workout detection | Needs data the ring has to send | **Not implemented** |

Every formula, its source, and what is approximated is in `docs/METHODS.md`.

## Layout

```
web/                    the app: static files, no build step
  index.html, app.js, styles.css
  src/formulas.js       metric formulas and constants (from whoop-formulas)
  src/signal.js         beat cleaning, per-minute aggregation, sleep detection
  src/pipeline.js       minute records -> daily summaries
  src/ble.js            Web Bluetooth connection and Heart Rate Measurement parser
  src/store.js          IndexedDB storage for minutes and settings
  src/simulator.js      synthetic data for the demo and tests
tests/                  node:test suites
serve.mjs               static server, HTTP or HTTPS
docs/PROTOCOL_CAPTURE.md   how to learn the ring's Bluetooth protocol
docs/METHODS.md            every formula, its source and its limits
```

## Next steps, in order

1. **Capture the ring's protocol** (`docs/PROTOCOL_CAPTURE.md`). Step 1 takes about 10 minutes with a free iPhone app and tells us whether the standard Heart Rate service is there.
2. **Test the web app in Bluefy** against the real ring, if step 1 shows 0x180D.
3. **Write a ring driver** in `web/src/ble.js` for the vendor protocol, if it is not.
4. **Decide on native** for overnight sync, once you've seen how Bluefy behaves.
5. **Check the scores against real data.** The upstream constants were fitted to one wearer's WHOOP data. Nothing here has been validated on your data yet.

## Licences and attribution

- `web/src/formulas.js` uses the constants and formula shapes from `majcheradam/whoop-formulas` (MIT), which were checked against its `constants.json` and `formulas.py`.
- Only methods were taken from `OpenStrap/analytics` (AGPL-3.0) and `NoopApp/noop` (PolyForm Noncommercial). No code was copied from either. Check the licence before porting any code from them, since AGPL and non-commercial terms would apply.
- Not affiliated with WHOOP or the JRing vendor. Not a medical device. Scores are estimates.
