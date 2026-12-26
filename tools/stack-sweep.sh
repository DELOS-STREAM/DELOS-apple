#!/bin/sh
# Opens every screen of the demo in an iPhone simulator on half a device's main stack (512 KB) and fails when DELOS ends on one of them:
# a view body whose type is nested too deep (docs/BUILDING.md, "The main thread's stack in simulators").
#   sh tools/stack-sweep.sh [folder for the screenshots]
# DELOS_DERIVED_DATA sets the derived data folder (default /tmp/delos-dd). A fresh simulator is created and deleted. About 7 minutes.
set -eu
cd "$(dirname "$0")/.."
dd="${DELOS_DERIVED_DATA:-/tmp/delos-dd}-stack"
shots=${1:-}
bundle=io.github.meitoncz.delos.debug

# The later size wins over the 1 MB of Config/Debug.xcconfig
xcodebuild -quiet -project DELOS.xcodeproj -scheme DELOS -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$dd" ENABLE_USER_SCRIPT_SANDBOXING=NO ENABLE_DEBUG_DYLIB=NO OTHER_LDFLAGS='$(inherited) -Wl,-stack_size,0x80000' build
app="$dd/Build/Products/Debug-iphonesimulator/DELOS.app"
otool -l "$app/DELOS" | grep -q 'stacksize 524288' || { echo "The app was not linked with the small stack"; exit 1; }

udid=$(xcrun simctl create "delos-stack-$$" com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max com.apple.CoreSimulator.SimRuntime.iOS-27-2)
trap 'xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true; xcrun simctl delete "$udid" >/dev/null 2>&1 || true' EXIT
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$app"

failed=0
# <name> <seconds> <launch arguments...>
try() {
    name=$1 seconds=$2
    shift 2
    xcrun simctl terminate "$udid" $bundle >/dev/null 2>&1 || true
    pid=$(xcrun simctl launch "$udid" $bundle -DelosDemo YES -DelosMuteMedia YES -DelosDemoInput controller "$@" | awk '{print $2}')
    sleep "$seconds"
    if [ -n "$shots" ]; then mkdir -p "$shots"; xcrun simctl io "$udid" screenshot "$shots/$name.png" >/dev/null 2>&1 || true; fi
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then echo "ok    $name"; else echo "ENDED $name"; failed=1; fi
}
for screen in start home devices profile pair create artwork appsettings pssettings phonekey reportcode streampreview benchmark tutorial \
    settings:stream settings:audio settings:controls settings:appearance settings:covers settings:devices settings:about; do
    try "$(echo "$screen" | tr : -)" 6 -DelosScreen "$screen"
done
try overview 14 -DelosScreen home -DelosDemoCommands "w4 up w2 down"
try sidemenu 9 -DelosScreen home -DelosDemoCommands "w4 menu"
try options 9 -DelosScreen home -DelosDemoCommands "w4 options"
try filter 9 -DelosScreen home -DelosDemoCommands "w4 toast"
try stream 18 -DelosScreen stream -DelosDemoCommands "w7 streammenu w2 right right accept"
try geranos 18 -DelosScreen stream -DelosDemoStreamSettings "checkbox_geranos=true"
try psdock 12 -DelosScreen psdock -DelosPlayStationDemo YES -DelosPlayStationDock YES
[ $failed = 0 ] && echo "== every screen fits half a device's stack"
exit $failed
