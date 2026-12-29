#!/bin/sh
# Taps and drags DELOS in an iPhone or iPad simulator with real touches (XCUITest): scrolling, sideways swipes, the pinch, taps and long presses, which
# neither a package test nor the demo harness's commands reach. Boots the simulator when it is off and shuts it down again.
#   sh tools/touch.sh [ipad|iphone|closed|open|book|clamshell|tall|tent] [test name]          a pose: iPhone Duo's window on the iPad
# DELOS_DERIVED_DATA sets the derived data folder (default /tmp/delos-dd), as in tools/test.sh; DELOS_TOUCH_APP an app that is built already.
set -eu
cd "$(dirname "$0")/.."
dd="${DELOS_DERIVED_DATA:-/tmp/delos-dd}"
shape="${1:-ipad}"
device="iPad Pro 13-inch"
window=
arguments="-DelosDuoPose $shape"
case "$shape" in
    ipad) arguments= ;;
    iphone) arguments=; device="iPhone 18 Pro Max" ;;
    closed) window=466x678 ;;
    tent) window=678x466 ;;
    open | book) window=951x669 ;;
    clamshell | tall) window=669x951 ;;
    *) echo "touch.sh: unknown shape $shape" >&2; exit 1 ;;
esac
udid=$(xcrun simctl list devices available | grep -F "    $device" | head -n 1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
[ -n "$udid" ] || { echo "touch.sh: no $device simulator" >&2; exit 1; }

app="${DELOS_TOUCH_APP:-}"
if [ -z "$app" ]; then
    xcodebuild -quiet -project DELOS.xcodeproj -scheme DELOS -configuration Debug \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$dd" CODE_SIGNING_ALLOWED=NO build
    app="$dd/Build/Products/Debug-iphonesimulator/DELOS.app"
fi
if ! xcrun simctl list devices booted | grep -qF "$udid"; then
    xcrun simctl boot "$udid"
    trap 'xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true' EXIT
fi
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$app"
TEST_RUNNER_DELOS_ARGUMENTS="$arguments" TEST_RUNNER_DELOS_WINDOW="$window" xcodebuild -project tools/ui/touch/Touch.xcodeproj -scheme Touch \
    -destination "id=$udid" -derivedDataPath "$dd-touch" ${2:+-only-testing:Touch/TouchTests/$2} test
