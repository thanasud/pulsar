#!/usr/bin/env bash
#
# Sign a Pulsar IPA built by the "Release Pulsar iOS" workflow (target: testflight) with the owner's own Apple
# Developer team and send it to TestFlight. Runs on the owner's Mac: the account signed in to Xcode does the signing,
# so no key or certificate is ever stored in this repository or on GitHub.
#
# Usage:
#   PULSAR_TEAM_ID=XXXXXXXXXX Tools/testflight.sh check  Pulsar-13.3.1.ipa   # changes nothing in the Apple account
#   PULSAR_TEAM_ID=XXXXXXXXXX Tools/testflight.sh sign   Pulsar-13.3.1.ipa   # may create the App IDs and certificate
#   PULSAR_TEAM_ID=XXXXXXXXXX Tools/testflight.sh upload Pulsar-13.3.1.ipa   # signs and sends to App Store Connect

set -euo pipefail

MODE="${1:?usage: $0 check|sign|upload <path/to/Pulsar.ipa>}"
IPA="${2:?usage: $0 check|sign|upload <path/to/Pulsar.ipa>}"
TEAM="${PULSAR_TEAM_ID:?set PULSAR_TEAM_ID to the 10-character team ID}"
[[ -f "$IPA" ]] || { echo "IPA not found: $IPA" >&2; exit 1; }

DESTINATION=export
UPDATES=(-allowProvisioningUpdates)
case "$MODE" in
  check) UPDATES=() ;;
  sign) ;;
  upload) DESTINATION=upload ;;
  *) echo "unknown mode: $MODE" >&2; exit 1 ;;
esac

"$(dirname "$0")/check_pulsar_ipa.sh" "$IPA" com.thanasud

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/pulsar-testflight.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
unzip -q "$IPA" -d "$STAGE"
APP=$(find "$STAGE/Payload" -maxdepth 1 -name '*.app' -type d)
INFO="$APP/Info.plist"
get() { /usr/libexec/PlistBuddy -c "Print :$1" "$2"; }

[[ -f "$APP/PrivacyInfo.xcprivacy" && -f "$APP/PlugIns/NOOPWidgets.appex/PrivacyInfo.xcprivacy" ]] || {
  echo "The privacy manifest is missing; App Store Connect would refuse this build" >&2; exit 1;
}
[[ "$(get ITSAppUsesNonExemptEncryption "$INFO")" == "false" ]] || { echo "No answer about encryption" >&2; exit 1; }

# An archive like the one Xcode makes. The app keeps its ad-hoc signature, whose entitlements the export reads.
ARCHIVE="$STAGE/Pulsar.xcarchive"
mkdir -p "$ARCHIVE/Products/Applications"
mv "$APP" "$ARCHIVE/Products/Applications/"
APP="$ARCHIVE/Products/Applications/$(basename "$APP")"
INFO="$APP/Info.plist"
VERSION=$(get CFBundleShortVersionString "$INFO")
BUILD=$(get CFBundleVersion "$INFO")
cat > "$ARCHIVE/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>ApplicationProperties</key>
	<dict>
		<key>ApplicationPath</key><string>Applications/$(basename "$APP")</string>
		<key>Architectures</key><array><string>arm64</string></array>
		<key>CFBundleIdentifier</key><string>$(get CFBundleIdentifier "$INFO")</string>
		<key>CFBundleShortVersionString</key><string>$VERSION</string>
		<key>CFBundleVersion</key><string>$BUILD</string>
		<key>SigningIdentity</key><string>-</string>
		<key>Team</key><string>$TEAM</string>
	</dict>
	<key>ArchiveVersion</key><integer>2</integer>
	<key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
	<key>Name</key><string>Pulsar</string>
	<key>SchemeName</key><string>NOOPiOS</string>
</dict>
</plist>
PLIST

# Internal testing only: such a build can never be sent to other people or to the App Store.
cat > "$STAGE/options.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key><string>$DESTINATION</string>
	<key>manageAppVersionAndBuildNumber</key><false/>
	<key>method</key><string>app-store-connect</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>$TEAM</string>
	<key>testFlightInternalTestingOnly</key><true/>
	<key>uploadSymbols</key><false/>
</dict>
</plist>
PLIST
plutil -lint -s "$ARCHIVE/Info.plist" "$STAGE/options.plist"

OUT="$(cd "$(dirname "$IPA")" && pwd)/testflight-$VERSION-$BUILD"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$STAGE/options.plist" \
  -exportPath "$OUT" ${UPDATES[@]+"${UPDATES[@]}"}
echo "✓ $MODE finished for Pulsar $VERSION ($BUILD)"
