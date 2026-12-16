#!/bin/sh
# Packs a signed (and, for a release, notarized) DELOS.app into the Mac disk image with the drag-to-Applications window.
#   sh tools/dmg.sh path/to/DELOS.app path/to/DELOS-<version>.dmg
# Needs dmgbuild (`pip install dmgbuild`, Python 3). The window layout and background are in tools/dmg/.
set -eu
cd "$(dirname "$0")/.."
app=$1
out=$2
[ -d "$app" ] || { echo "error: $app is not an app bundle" >&2; exit 1; }
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
rm -f "$out"
# The app goes in unchanged: hiding its ".app" extension (SetFile -a E) adds a FinderInfo attribute that a strict
# signature check rejects ("Disallowed xattr com.apple.FinderInfo").
"${DMGBUILD:-dmgbuild}" -s tools/dmg/settings.py -D app="$app" "DELOS $version" "$out"
echo "$out"
