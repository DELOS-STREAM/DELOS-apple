#!/bin/sh
# Builds DELOS for iPhone/iPad and Apple TV on a CI runner and uploads both to App Store Connect for INTERNAL TestFlight
# testing (owner, 2026-12-18: a team member's push to the `release/testflight` branch reaches the internal testers without the
# owner's Mac). Same steps as tools/release-testflight.sh: archive (Release) → export with the Apple Distribution
# certificate → re-sign with the team-id requirement (tools/resign-ipa.sh) → upload with the App Store Connect API key.
# Differences: signing is manual with the App Store profiles the workflow installs (the API key has no access to
# cloud-managed certificates, so automatic signing finds no profile on the runner), the build number is the
# version's base with 1000 + the run number (10700.1042) so it never collides with the owner's manual uploads
# (10700.1, 10700.2, …), and nothing is sent to the external group: internal testers get the build by the internal
# group's automatic distribution.
# Needs in the environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (the .p8), BUILD_SUFFIX (the run number), and the
# Apple Distribution identity in the default keychain search list (the workflow imports it).
set -eu
cd "$(dirname "$0")/.."
: "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}" "${ASC_KEY_PATH:?}" "${BUILD_SUFFIX:?}"
base=$(sed -n 's/^CURRENT_PROJECT_VERSION = \([0-9]*\).*/\1/p' Config/Version.xcconfig)
build="$base.$((1000 + BUILD_SUFFIX))"
version=$(sed -n 's/^MARKETING_VERSION = //p' Config/Version.xcconfig)
# Only the app's version file: the Kishi driver keeps its own CURRENT_PROJECT_VERSION (Config/KishiDriver.xcconfig)
sed -i '' "s/^CURRENT_PROJECT_VERSION = .*/CURRENT_PROJECT_VERSION = $build/" Config/Version.xcconfig
auth="-allowProvisioningUpdates -authenticationKeyPath $ASC_KEY_PATH -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# The App Store profiles by name ("DELOS … App Store CI", valid until 2027-12-16; docs/INTERNAL_TESTFLIGHT.md); the
# workflow installs them from the testflight environment's secrets
export_plist() {
    cat > "$work/export-$1.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>export</string>
<key>teamID</key><string>5T7ZKH8N7Y</string>
<key>signingStyle</key><string>manual</string>
<key>signingCertificate</key><string>Apple Distribution</string>
<key>provisioningProfiles</key><dict>$2</dict>
<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
}
export_plist ios "<key>io.github.meitoncz.delos</key><string>DELOS iOS App Store CI</string>"
export_plist tvos "<key>io.github.meitoncz.delos</key><string>DELOS tvOS App Store CI</string><key>io.github.meitoncz.delos.topshelf</key><string>DELOS TopShelf tvOS App Store CI</string>"
# XBOX play, consoles and cloud, as in the release (docs/XBOX.md, "The switches")
export DELOS_XBOX=1 DELOS_XBOX_CLOUD=1
for platform in iOS tvOS; do
    name=$(echo "$platform" | tr A-Z a-z)
    # tvOS archives unsigned: automatic signing would want a development profile, which needs a registered Apple TV
    sign=""; [ "$platform" = tvOS ] && sign="CODE_SIGNING_ALLOWED=NO"
    # shellcheck disable=SC2086
    xcodebuild -quiet archive -project DELOS.xcodeproj -scheme DELOS -configuration Release \
        -destination "generic/platform=$platform" -archivePath "$work/$name.xcarchive" $auth \
        DELOS_EMBED_KISHI_DRIVER=NO $sign
    python3 tools/xbox/check_absent.py --present "$work/$name.xcarchive/Products"
    # shellcheck disable=SC2086
    xcodebuild -quiet -exportArchive -archivePath "$work/$name.xcarchive" -exportOptionsPlist "$work/export-$name.plist" \
        -exportPath "$work/$name"
    ipa="$work/DELOS-$platform-$build.ipa"
    cp "$work/$name/DELOS.ipa" "$ipa"
    sh tools/resign-ipa.sh "$ipa"
    type=$([ "$platform" = tvOS ] && echo appletvos || echo ios)
    xcrun altool --upload-package "$ipa" --type "$type" --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" \
        --apple-id 6848021636 --bundle-id io.github.meitoncz.delos --bundle-version "$build" --bundle-short-version-string "$version"
done
echo "uploaded build $build of $version for internal testing"
