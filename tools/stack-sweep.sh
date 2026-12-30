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
# Seen already, or they stand in front of the screen: the device benchmark and the first-use hints
seen="-gpuFit.deviceBenchmarkSeen YES"
for hint in home game_info stream stream_menu guide playstation; do seen="$seen -hint_done_$hint YES"; done
# <name> <seconds> <launch arguments...>
try() {
    name=$1 seconds=$2
    shift 2
    xcrun simctl terminate "$udid" $bundle >/dev/null 2>&1 || true
    pid=$(xcrun simctl launch "$udid" $bundle -DelosDemo YES -DelosMuteMedia YES \
        -DelosDemoInput "${input:-controller}" $seen "$@" | awk '{print $2}')
    sleep "$seconds"
    if [ -n "$shots" ]; then mkdir -p "$shots"; xcrun simctl io "$udid" screenshot "$shots/$name.png" >/dev/null 2>&1 || true; fi
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then echo "ok    $name"; else echo "ENDED $name"; failed=1; fi
}
for screen in start startscreen home homeoffline devices profile pair create artwork appsettings pssettings phonekey reportcode debuginfo \
    streampreview tutorial; do
    try "$screen" 6 -DelosScreen "$screen"
done
for tab in stream display audio controls appearance covers devices about; do
    try "settings-$tab" 6 -DelosScreen "settings:$tab" -DelosSettings "$tab"
done
# The benchmark counts as seen for the others only
try benchmark 8 -DelosScreen benchmark
try overview 12 -DelosScreen home -DelosDemoCommands "w4 up"
try overview-page 16 -DelosScreen home -DelosDemoCommands "w4 up w3 down w1 down w1 down"
try sidemenu 9 -DelosScreen home -DelosDemoCommands "w4 menu"
try options 9 -DelosScreen home -DelosDemoCommands "w4 options"
try filter 9 -DelosScreen home -DelosDemoCommands "w4 toast"
try playstation 9 -DelosScreen startscreen -DelosDemoCommands "w3 nexttab"
try stream 14 -DelosScreen stream
try streammenu 18 -DelosScreen stream -DelosDemoCommands "w7 streammenu"
try streampage 20 -DelosScreen stream -DelosDemoCommands "w7 streammenu w2 right right accept"
# A connected controller hides DELOS Geranos
input=touch
try geranos 18 -DelosScreen stream -DelosDemoStreamSettings "checkbox_geranos=true"
input=controller
# Built in Debug only (docs/XBOX.md)
try xboxcloud 9 -DelosScreen xboxcloud
try xboxcloud-start 11 -DelosScreen xboxcloud -DelosDemoCommands "w4 accept"
try xboxcloud-filter 11 -DelosScreen xboxcloud -DelosDemoCommands "w4 toast"
try xboxcloud-info 13 -DelosScreen xboxcloud -DelosDemoCommands "w4 x w3 down down"
# The list of servers in Settings, XBOX, Region: a list that stands in the row's own window
try xboxcloud-servers 14 -DelosScreen xbox-settings -DelosXboxPreview ready -DelosXboxServers chosen -DelosDemoCommands "pad w1 nexttab nexttab w1 accept"
try psdock 12 -DelosScreen psdock -DelosPlayStationDemo YES -DelosPlayStationDock YES
[ $failed = 0 ] && echo "== every screen fits half a device's stack"
exit $failed
