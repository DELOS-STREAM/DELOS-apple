#!/bin/sh
# Builds the signed and notarized DELOS for Mac disk image of a release, on the owner's Mac (the owner signs every
# release himself, as on Android: no signing key or Apple account in CI).
#   sh tools/release-mac.sh 1.7.0
# Output: ~/Releases/DELOS-<version>/DELOS-<version>-mac.dmg
# Needs, once:
#   - a "Developer ID Application" certificate (Xcode → Settings → Accounts → Manage Certificates → + → Developer ID
#     Application; only the team's Account Holder can create it),
#   - notarytool credentials in the keychain under the profile DELOS-notary:
#       xcrun notarytool store-credentials DELOS-notary --apple-id <Apple ID> --team-id 5T7ZKH8N7Y
#     (asks for an app-specific password from https://account.apple.com → Sign-In and Security),
#   - dmgbuild (`pip install dmgbuild`, or DMGBUILD=/path/to/dmgbuild).
set -eu
cd "$(dirname "$0")/.."
version=${1:?usage: sh tools/release-mac.sh <version>}
grep -q "^MARKETING_VERSION = $version$" Config/Version.xcconfig || { echo "error: Config/Version.xcconfig is not $version" >&2; exit 1; }
out="$HOME/Releases/DELOS-$version"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"

xcodebuild -quiet archive -project DELOS.xcodeproj -scheme DELOS -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$work/DELOS.xcarchive" -allowProvisioningUpdates

cat > "$work/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>developer-id</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>5T7ZKH8N7Y</string>
</dict></plist>
PLIST
xcodebuild -quiet -exportArchive -archivePath "$work/DELOS.xcarchive" -exportOptionsPlist "$work/export.plist" \
    -exportPath "$work/export" -allowProvisioningUpdates
app="$work/export/DELOS.app"

dmg="$out/DELOS-$version-mac.dmg"
sh tools/dmg.sh "$app" "$dmg"
codesign --sign "Developer ID Application" --timestamp "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile DELOS-notary --wait
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
shasum -a 256 "$dmg"
echo "$dmg"
