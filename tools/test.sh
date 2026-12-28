#!/bin/sh
# Every check that runs without a device: the package tests on the Mac, the core's counter test, the app build for the iOS and tvOS
# simulators and for the Mac, the repository tools. Exit code 0 when all pass.
#   sh tools/test.sh
# DELOS_DERIVED_DATA sets the simulator builds' derived data folder (default /tmp/delos-dd) and, with "-mac" appended,
# the Mac build's, so parallel worktrees do not lock each other's build database.
set -eu
cd "$(dirname "$0")/.."
dd="${DELOS_DERIVED_DATA:-/tmp/delos-dd}"

echo "== package tests (swift test)"
(cd Packages/DelosKit && swift test --quiet)

echo "== package without XBOX play (DELOS_XBOX=0)"
(cd Packages/DelosKit && DELOS_XBOX=0 swift build --quiet --scratch-path .build/without-xbox)

echo "== core tests (delos-common-c)"
# The video packet counters of the statistics (#10): FEC recovered/failed, out of sequence and invalid must count
sh ThirdParty/delos-common-c/tools/rtp_video_stats_test.sh >/dev/null

echo "== core tests (XBOX transport)"
sh tools/xbox/test-transport.sh >/dev/null

echo "== app build: iOS Simulator"
xcodebuild -quiet -project DELOS.xcodeproj -scheme DELOS -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$dd" build
echo "== app build: tvOS Simulator"
xcodebuild -quiet -project DELOS.xcodeproj -scheme DELOS -configuration Debug \
    -destination 'generic/platform=tvOS Simulator' -derivedDataPath "$dd" build
# Apple TV's display criteria are an AVKit category on UIWindow: without AVKit loaded, a stream start crashes (#96)
tv="$dd/Build/Products/Debug-appletvsimulator/DELOS.app"
otool -L "$tv/DELOS" $(ls "$tv/DELOS.debug.dylib" 2>/dev/null) | grep -q '/AVKit.framework/' \
    || { echo "The tvOS app does not link AVKit"; exit 1; }
# A Debug build has XBOX play: what tools/xbox/check_absent.py looks for in a release has to be found in it
python3 tools/xbox/check_absent.py --present "$tv"

echo "== app build: macOS (ad hoc signed)"
DELOS_MAC_DERIVED_DATA="$dd-mac" sh tools/mac.sh build

echo "== repository tools"
python3 tools/docs/check_links.py
python3 tools/docs/check_platform.py
python3 -m unittest discover -s tools/docs 2>&1 | tail -n 1
python3 -m unittest discover -s tools/l10n 2>&1 | tail -n 1
python3 tools/l10n/check_usage.py
python3 tools/ui/check_glass.py
python3 -m unittest discover -s tools/ui 2>&1 | tail -n 1
python3 tools/effects/check_effects.py
python3 -m unittest discover -s tools/effects 2>&1 | tail -n 1
python3 tools/xbox/check_core.py
python3 -m unittest discover -s tools/xbox 2>&1 | tail -n 1
python3 tools/test_testflight_distribute.py
sh tools/hooks/test-commit-msg.sh
sh tools/hooks/test-check-branch-name.sh
echo "== all checks passed"
