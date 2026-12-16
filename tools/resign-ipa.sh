#!/bin/sh
#   sh tools/resign-ipa.sh path/to/DELOS.ipa   (needs the Apple Distribution certificate in the keychain)
# Re-signs an exported .ipa with a designated requirement on the team id (OU) instead of the certificate's common name.
# The common name "MICHAL ŠALATI" carries an Š that codesign writes decomposed (S + combining caron) into the default
# requirement, while the certificate holds it composed, so the signature "does not satisfy its designated requirement"
# and App Store Connect rejects it (90035).
set -eu
ipa=$1; team=5T7ZKH8N7Y
id=$(security find-identity -v -p codesigning | grep "Apple Distribution" | head -1 | awk '{print $2}')
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
cd "$w"; unzip -q "$ipa"
sign() {
  p=$1
  bid=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$p/Info.plist" 2>/dev/null || true)
  ent="$w/ent.plist"; codesign -d --entitlements :- "$p" > "$ent" 2>/dev/null || true
  req="designated => anchor apple generic and identifier \"$bid\" and certificate leaf[subject.OU] = \"$team\" and certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */"
  if [ -s "$ent" ]; then codesign -f -s "$id" --entitlements "$ent" -r="$req" "$p"; else codesign -f -s "$id" -r="$req" "$p"; fi
}
for f in Payload/*.app/Frameworks/*.framework Payload/*.app/PlugIns/*.appex; do [ -e "$f" ] && sign "$f"; done
sign Payload/*.app
codesign --verify --deep --strict -v Payload/*.app
rm -f "$ipa"; zip -qry "$ipa" Payload $( [ -d SwiftSupport ] && echo SwiftSupport ) $( [ -d Symbols ] && echo Symbols )
echo "re-signed $ipa"
