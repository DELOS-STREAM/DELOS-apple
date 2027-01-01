#!/bin/sh
# Builds DELOS for iPhone/iPad and Apple TV and uploads both to App Store Connect (TestFlight), in one command:
#   sh tools/release-testflight.sh
# Archive (Release) → export for App Store Connect with the local Apple Distribution certificate → re-sign with the
# team-id requirement (tools/resign-ipa.sh; the Š of the certificate's name breaks the default one) → upload with an
# App Store Connect API key. The build number is CURRENT_PROJECT_VERSION in Config/Version.xcconfig; every upload of one
# version needs a new one (10700, 10700.1, 10700.2, …).
# Needs, once:
#   - the Apple Distribution certificate in the login keychain (docs/BUILDING.md, "Release signing"),
#   - an App Store Connect API key (Users and Access → Integrations → Team Keys, role App Manager): its .p8 file in
#     ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8 and ~/.appstoreconnect/delos.env with
#     ASC_KEY_ID=<key id> and ASC_ISSUER_ID=<issuer id>. Xcode's own upload fails for this team ("Unexpected nil property
#     at path: 'Actor/relationships/providerId'"); the API key does not go through the Xcode account.
#   - in the same delos.env, DELOS_ANNOUNCE_COMMAND='<command>': what tells the DELOS bot that a build is public
#     (docs/BUILDING.md, "Telling the bot").
# DELOS_UPLOAD_ONLY=YES uploads without giving the build to the testers.
# DELOS_EMBED_KISHI_DRIVER=YES once Apple approves the DriverKit entitlements (DELOS-apple#89); NO until then.
set -eu
cd "$(dirname "$0")/.."
. "$HOME/.appstoreconnect/delos.env"
: "${ASC_KEY_ID:?missing in ~/.appstoreconnect/delos.env}" "${ASC_ISSUER_ID:?missing in ~/.appstoreconnect/delos.env}"
[ "${DELOS_UPLOAD_ONLY:-NO}" = YES ] || : "${DELOS_ANNOUNCE_COMMAND:?missing in ~/.appstoreconnect/delos.env, see docs/BUILDING.md}"
kishi=${DELOS_EMBED_KISHI_DRIVER:-NO}
build=$(sed -n 's/^CURRENT_PROJECT_VERSION = //p' Config/Version.xcconfig)
out="$HOME/Releases/DELOS-apple-$build"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"
cat > "$work/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>export</string>
<key>teamID</key><string>5T7ZKH8N7Y</string>
<key>signingStyle</key><string>automatic</string>
<key>signingCertificate</key><string>Apple Distribution</string>
<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
# XBOX console play is in from 1.8.0; the cloud (Game Pass) only with DELOS_XBOX_CLOUD=1, since App Review may ask for Microsoft's
# permission (guideline 5.2.2). Without it nothing of the cloud is compiled (docs/XBOX.md, "The switches")
export DELOS_XBOX=1 DELOS_XBOX_CLOUD="${DELOS_XBOX_CLOUD:-0}"
case "$DELOS_XBOX_CLOUD" in
    0) xbox_check=--without-cloud ;;
    1) xbox_check=--present ;;
    *) echo "release-testflight: DELOS_XBOX_CLOUD is 0 or 1" >&2; exit 1 ;;
esac
for platform in iOS tvOS; do
    name=$(echo "$platform" | tr A-Z a-z)
    # tvOS archives unsigned: automatic signing would want a development profile, which needs a registered Apple TV
    sign=""; [ "$platform" = tvOS ] && sign="CODE_SIGNING_ALLOWED=NO"
    xcodebuild -quiet archive -project DELOS.xcodeproj -scheme DELOS -configuration Release \
        -destination "generic/platform=$platform" -archivePath "$work/$name.xcarchive" -allowProvisioningUpdates \
        DELOS_EMBED_KISHI_DRIVER="$kishi" $sign
    python3 tools/xbox/check_absent.py "$xbox_check" "$work/$name.xcarchive/Products"
    xcodebuild -quiet -exportArchive -archivePath "$work/$name.xcarchive" -exportOptionsPlist "$work/export.plist" \
        -exportPath "$work/$name" -allowProvisioningUpdates
    # A build without the report service cannot send a tester's log (10702.1), one without the metadata service has no game details
    for key in DelosReportsURL DelosMetadataURL; do
        [ -n "$(plutil -extract "$key" raw "$(find "$work/$name.xcarchive/Products/Applications" -maxdepth 2 -name Info.plist)")" ] ||
            { echo "release-testflight: $key is empty, see Config/Local.example.xcconfig" >&2; exit 1; }
    done
    ipa="$out/DELOS-$platform-$build.ipa"
    cp "$work/$name/DELOS.ipa" "$ipa"
    sh tools/resign-ipa.sh "$ipa"
    type=$([ "$platform" = tvOS ] && echo appletvos || echo ios)
    xcrun altool --upload-package "$ipa" --type "$type" --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" \
        --apple-id 6848021636 --bundle-id io.github.meitoncz.delos \
        --bundle-version "$build" --bundle-short-version-string "$(sed -n 's/^MARKETING_VERSION = //p' Config/Version.xcconfig)"
done
echo "uploaded build $build (ipas in $out)"
# Once App Store Connect has processed it, the build goes to the external testers (first build of a version: submitted
# for Beta App Review). A background process then waits until they can install it and tells the bot, which announces the version
# when Android and Linux are out too
if [ "${DELOS_UPLOAD_ONLY:-NO}" = YES ]; then
    echo "not given to the testers: python3 tools/testflight-distribute.py $build && python3 tools/testflight-distribute.py $build --watch-public"
else
    python3 tools/testflight-distribute.py "$build"
    python3 tools/testflight-distribute.py "$build" --watch-public
fi
