# Ring Health, native iPhone app

SwiftUI and CoreBluetooth. It uses the same formulas and constants as the web app in `web/src/`, so
both apps give the same numbers from the same minutes.

**Status:** the code parses, and the analytics layer passes all 31 unit tests on Swift 6.0 (Linux,
with stand-ins for CoreBluetooth and Combine). It has **not been built in Xcode or run on an
iPhone or a ring yet.** The first build on your Mac is the first real test. Send me the first error
output if it fails.

## What you need

- A Mac with **Xcode 15 or newer** (from the App Store). Open it once so it finishes installing.
- **XcodeGen**, which generates the Xcode project from `project.yml`: `brew install xcodegen`
- Your Apple ID in Xcode: Xcode > Settings > Accounts > **+** > Apple ID. A free account is enough.
- The iPhone on **iOS 16 or newer**, connected with a cable. On the iPhone, turn on
  Settings > Privacy & Security > **Developer Mode** (it restarts the phone) and trust the Mac when asked.
- **Close the JRing app** on the phone before you connect. Most rings accept one phone at a time.

## Steps

```sh
cd ios
# 1. Make the bundle id yours. Set PRODUCT_BUNDLE_IDENTIFIER in project.yml (both targets) and
#    BUNDLE_ID in scripts/build.sh to the same unique value, such as com.yourname.ringhealth.
# 2. Run the unit tests on a simulator. This also generates RingHealth.xcodeproj.
scripts/build.sh test
# 3. Find the iPhone's id, then build, install and launch it.
xcrun devicectl list devices
DEVICE_ID=<the id> scripts/build.sh device
```

If Xcode says "Signing for RingHealth requires a development team", open `RingHealth.xcodeproj`,
select the RingHealth target > Signing & Capabilities, and choose your Personal Team.

On the iPhone, the first launch may need Settings > General > VPN & Device Management, then trust
your Apple ID under Developer App.

Free-account apps stop opening after **7 days**. Run step 3 again to re-sign.

## Using the app

- **Today:** recovery, strain, sleep and heart figures for the latest night and day.
- **Trends:** recovery chart and a day list.
- **Ring:** tap **Scan for ring**, then tap your ring in the list. The app reconnects to the last ring
  it used. The **Services the ring exposes** list shows what the ring advertises. If it says there is
  no standard heart rate service (0x180D), the ring speaks its own protocol. Copy that list; it is
  the input for the protocol work in `docs/PROTOCOL_CAPTURE.md`. The app only subscribes to the heart
  rate and reads the battery. It never writes to the ring.
- **Settings:** age, an optional measured max heart rate, export as JSON, demo data, erase.
  Use **Load demo data** to try the app without a ring.

## Files

| Path | What it is |
| --- | --- |
| `project.yml` | XcodeGen spec: app and test targets, Info.plist keys, background Bluetooth mode |
| `RingHealth/App/` | App entry point and `AppModel`, the state that the screens read |
| `RingHealth/Ring/` | CoreBluetooth connection and the heart-rate parser |
| `RingHealth/Analytics/` | Port of `web/src/formulas.js`, `signal.js`, `pipeline.js` and `simulator.js` |
| `RingHealth/Model/` | Minute record, settings and day summary types |
| `RingHealth/Storage/` | One JSON file in Application Support |
| `RingHealth/UI/` | SwiftUI screens: Today, Trends, Ring, Settings |
| `RingHealthTests/` | XCTest cases with the same worked examples as `tests/*.test.mjs` |
| `scripts/build.sh` | Generate, test, build for the iPhone, install, launch |

## Limits

- **Overnight tracking is not proven.** The app asks iOS for background Bluetooth
  (`bluetooth-central`), and reconnects with a pending connect. Test a whole night before you rely on it.
- **No motion data.** The standard heart rate service has no motion field, so sleep detection uses heart
  rate alone. The web version works the same way.
- **HealthKit is not used.** It needs a paid developer account.
- **Sleep stages, recovery and strain are estimates** from one wearer's fitted formulas
  (`docs/METHODS.md`). They are not WHOOP's scores and not medical advice.
- Demo data comes from a different random generator than the web app, so the demo numbers differ.
  The rules and the checks are the same.
