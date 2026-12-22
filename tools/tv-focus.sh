#!/bin/sh
# Drives DELOS in the Apple TV simulator with the simulator's Siri Remote (XCUITest, never the Mac's keyboard) and checks where the
# system focus goes: the demo harness's Home, artwork and dialogs. Boots the simulator when it is off and shuts it down again.
#   sh tools/tv-focus.sh [test name]
# DELOS_DERIVED_DATA sets the derived data folder (default /tmp/delos-dd), as in tools/test.sh.
set -eu
cd "$(dirname "$0")/.."
dd="${DELOS_DERIVED_DATA:-/tmp/delos-dd}"
udid=$(xcrun simctl list devices available | grep -F "    Apple TV 4K (4th generation) (at 1080p) (" | head -n 1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
[ -n "$udid" ] || { echo "tv-focus.sh: no Apple TV 4K (4th generation) (at 1080p) simulator" >&2; exit 1; }

xcodebuild -quiet -project DELOS.xcodeproj -scheme DELOS -configuration Debug \
    -destination 'generic/platform=tvOS Simulator' -derivedDataPath "$dd" CODE_SIGNING_ALLOWED=NO build
if ! xcrun simctl list devices booted | grep -qF "$udid"; then
    xcrun simctl boot "$udid"
    trap 'xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true' EXIT
fi
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$dd/Build/Products/Debug-appletvsimulator/DELOS.app"
xcodebuild -quiet -project tools/ui/tv-focus/TvFocus.xcodeproj -scheme TvFocus -destination "id=$udid" \
    -derivedDataPath "$dd-tv-focus" ${1:+-only-testing:TvFocus/TvFocusTests/$1} test
