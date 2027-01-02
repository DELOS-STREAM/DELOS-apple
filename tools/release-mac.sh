#!/bin/sh
# Builds the signed and notarized DELOS for Mac disk image of a release and its Sparkle appcast, on the owner's Mac (the
# owner signs every release himself, as on Android: no signing key or Apple account in CI).
#   sh tools/release-mac.sh 1.7.0 [notes.md]   the release; notes.md: the release notes the update card shows (Markdown)
#   sh tools/release-mac.sh keys               once: makes the update key (see below) and prints its public half
# Output: ~/Releases/DELOS-<version>/DELOS-<version>-mac.dmg and appcast.xml; upload both to the GitHub release
# v<version>. Installed copies read the appcast of the latest release
# (https://github.com/DELOS-STREAM/DELOS-apple/releases/latest/download/appcast.xml) and update themselves with Sparkle
# (docs/ARCHITECTURE.md, "In-app update (Mac)").
# Needs, once:
#   - a "Developer ID Application" certificate (Xcode → Settings → Accounts → Manage Certificates → + → Developer ID
#     Application; only the team's Account Holder can create it),
#   - notarytool credentials in the keychain under the profile DELOS-notary:
#       xcrun notarytool store-credentials DELOS-notary --apple-id <Apple ID> --team-id 5T7ZKH8N7Y
#     (asks for an app-specific password from https://account.apple.com → Sign-In and Security),
#   - dmgbuild (`pip install dmgbuild`, or DMGBUILD=/path/to/dmgbuild),
#   - the update key: `sh tools/release-mac.sh keys` keeps a new EdDSA key in the login keychain (account DELOS; back it up,
#     a lost key means no copy can update again) and prints its public half for DELOS_SPARKLE_PUBLIC_KEY in
#     Config/Shared.xcconfig (docs/BUILDING.md, "Mac update key").
set -eu
cd "$(dirname "$0")/.."

# Sparkle's command-line tools, the version of the app's Sparkle package (DELOS.xcodeproj), checked against GitHub's digest
sparkle_version=2.11.0
sparkle_sha256=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
sparkle="$HOME/Library/Caches/DELOS/Sparkle-$sparkle_version"
sparkle_tools() {
    [ -x "$sparkle/bin/generate_appcast" ] && return
    archive=$(mktemp)
    curl -fsSL -o "$archive" "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-$sparkle_version.tar.xz"
    echo "$sparkle_sha256  $archive" | shasum -a 256 -c - >/dev/null || { echo "error: Sparkle's archive does not match its digest" >&2; exit 1; }
    mkdir -p "$sparkle"
    tar -xJf "$archive" -C "$sparkle"
    rm -f "$archive"
}

if [ "${1:-}" = keys ]; then
    sparkle_tools
    "$sparkle/bin/generate_keys" --account DELOS
    exit 0
fi

version=${1:?usage: sh tools/release-mac.sh <version> [notes.md]}
notes=${2:-}
grep -q "^MARKETING_VERSION = $version$" Config/Version.xcconfig || { echo "error: Config/Version.xcconfig is not $version" >&2; exit 1; }
grep -q '^DELOS_SPARKLE_PUBLIC_KEY = .' Config/Shared.xcconfig || { echo "error: DELOS_SPARKLE_PUBLIC_KEY is empty: run sh tools/release-mac.sh keys first" >&2; exit 1; }
[ -z "$notes" ] || [ -f "$notes" ] || { echo "error: no file $notes" >&2; exit 1; }
sparkle_tools
out="$HOME/Releases/DELOS-$version"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"

# XBOX play, consoles and cloud, is in from 1.8.0 (docs/XBOX.md, "The switches")
export DELOS_XBOX=1 DELOS_XBOX_CLOUD=1
xcodebuild -quiet archive -project DELOS.xcodeproj -scheme DELOS -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$work/DELOS.xcarchive" -allowProvisioningUpdates
python3 tools/xbox/check_absent.py --present "$work/DELOS.xcarchive/Products"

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

# The appcast of this release: one item, the disk image signed with the update key from the keychain (generate_appcast also
# checks that the key matches the app's SUPublicEDKey), its download on this release's page, and the notes embedded
feed="$work/feed"
mkdir "$feed"
cp "$dmg" "$feed/"
[ -z "$notes" ] || cp "$notes" "$feed/DELOS-$version-mac.md"
"$sparkle/bin/generate_appcast" --account DELOS --embed-release-notes \
    --download-url-prefix "https://github.com/DELOS-STREAM/DELOS-apple/releases/download/v$version/" -o "$out/appcast.xml" "$feed"
echo "$dmg"
echo "$out/appcast.xml"
