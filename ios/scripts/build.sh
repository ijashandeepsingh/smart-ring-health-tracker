#!/usr/bin/env bash
# Builds the iOS app with Xcode on a Mac, runs the unit tests on a simulator, and can install the
# app on a connected iPhone.
#
#   ios/scripts/build.sh test                       # generate the project and run the unit tests
#   DEVICE_ID=<id> ios/scripts/build.sh device      # build for the iPhone, install and launch it
#
# Find the iPhone's id with:  xcrun devicectl list devices
# Pick another simulator with:  SIM_DESTINATION="platform=iOS Simulator,name=iPhone 16" ios/scripts/build.sh test
set -euo pipefail

cd "$(dirname "$0")/.."
BUNDLE_ID="com.example.ringhealth"   # must match PRODUCT_BUNDLE_IDENTIFIER in project.yml
DERIVED="build/DerivedData"
SIM="${SIM_DESTINATION:-platform=iOS Simulator,name=iPhone 15}"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "XcodeGen is not installed. Install it once with: brew install xcodegen" >&2
  exit 1
fi

xcodegen generate

case "${1:-test}" in
  test)
    xcodebuild -project RingHealth.xcodeproj -scheme RingHealth \
      -destination "$SIM" -derivedDataPath "$DERIVED" test
    ;;
  device)
    : "${DEVICE_ID:?Set DEVICE_ID to the iPhone id shown by: xcrun devicectl list devices}"
    xcodebuild -project RingHealth.xcodeproj -scheme RingHealth \
      -configuration Debug -destination "id=$DEVICE_ID" \
      -derivedDataPath "$DERIVED" -allowProvisioningUpdates build
    APP="$DERIVED/Build/Products/Debug-iphoneos/RingHealth.app"
    xcrun devicectl device install app --device "$DEVICE_ID" "$APP"
    xcrun devicectl device process launch --device "$DEVICE_ID" "$BUNDLE_ID"
    ;;
  *)
    echo "usage: $0 [test|device]" >&2
    exit 2
    ;;
esac
