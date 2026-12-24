#!/usr/bin/env bash
#
# Verify a packaged Pulsar iOS .ipa before publishing:
# bundle layout, IDs, versions, App Group and HealthKit entitlements, code signature,
# Assets.car icons and image count, stripped symbol count, and size breakdown.
#
# Usage:
#   Tools/check_pulsar_ipa.sh path/to/Pulsar-13.1.2.ipa com.thanasud

set -euo pipefail

IPA="${1:?usage: $0 <path/to/Pulsar.ipa> <bundle-prefix>}"
PREFIX="${2:?usage: $0 <path/to/Pulsar.ipa> <bundle-prefix>}"

[[ -f "$IPA" ]] || { echo "IPA not found: $IPA" >&2; exit 1; }

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/check-pulsar-ipa.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT

unzip -q "$IPA" -d "$STAGE"

[[ -d "$STAGE/Payload" ]] || { echo "Payload directory missing in IPA" >&2; exit 1; }

APP_COUNT=$(find "$STAGE/Payload" -maxdepth 1 -name '*.app' -type d | wc -l | tr -d ' ')
[[ "$APP_COUNT" -eq 1 ]] || {
  echo "Expected exactly 1 .app in Payload, found $APP_COUNT" >&2
  exit 1
}
APP=$(find "$STAGE/Payload" -maxdepth 1 -name '*.app' -type d | head -1)
WIDGET="$APP/PlugIns/NOOPWidgets.appex"

[[ -d "$WIDGET" ]] || { echo "Missing widget extension: $WIDGET" >&2; exit 1; }
[[ ! -e "$APP/Watch" ]] || { echo "Unexpected Watch directory in IPA: $APP/Watch" >&2; exit 1; }
[[ ! -e "$APP/Extensions" ]] || { echo "Unexpected Extensions directory in IPA: $APP/Extensions" >&2; exit 1; }

if find "$APP" -name 'embedded.mobileprovision' -print -quit | grep -q .; then
  echo "Refusing IPA containing embedded.mobileprovision" >&2
  exit 1
fi

plist_get() {
  /usr/libexec/PlistBuddy -c "Print :$2" "$1"
}

APP_ID=$(plist_get "$APP/Info.plist" CFBundleIdentifier)
WIDGET_ID=$(plist_get "$WIDGET/Info.plist" CFBundleIdentifier)
EXPECTED_APP_ID="${PREFIX}.noopai"

[[ "$APP_ID" == "$EXPECTED_APP_ID" ]] || {
  echo "App CFBundleIdentifier '$APP_ID' != expected '$EXPECTED_APP_ID'" >&2
  exit 1
}
case "$WIDGET_ID" in
  "${APP_ID}".*) ;;
  *)
    echo "Widget CFBundleIdentifier '$WIDGET_ID' does not start with '${APP_ID}.'" >&2
    exit 1
    ;;
esac

APP_VER=$(plist_get "$APP/Info.plist" CFBundleShortVersionString)
WIDGET_VER=$(plist_get "$WIDGET/Info.plist" CFBundleShortVersionString)
[[ "$APP_VER" == "$WIDGET_VER" ]] || {
  echo "Version mismatch: app=$APP_VER widget=$WIDGET_VER" >&2
  exit 1
}

APP_BUILD=$(plist_get "$APP/Info.plist" CFBundleVersion)
WIDGET_BUILD=$(plist_get "$WIDGET/Info.plist" CFBundleVersion)
[[ "$APP_BUILD" == "$WIDGET_BUILD" ]] || {
  echo "Build mismatch: app=$APP_BUILD widget=$WIDGET_BUILD" >&2
  exit 1
}

APP_GROUP=$(plist_get "$APP/Info.plist" AppGroupIdentifier)
WIDGET_GROUP=$(plist_get "$WIDGET/Info.plist" AppGroupIdentifier)
[[ -n "$APP_GROUP" ]] || { echo "App AppGroupIdentifier is empty" >&2; exit 1; }
[[ "$APP_GROUP" == "$WIDGET_GROUP" ]] || {
  echo "AppGroupIdentifier mismatch: app=$APP_GROUP widget=$WIDGET_GROUP" >&2
  exit 1
}

APP_ENT="$STAGE/app-ent.plist"
WIDGET_ENT="$STAGE/widget-ent.plist"
codesign -d --entitlements :- "$APP" 2>/dev/null > "$APP_ENT"
codesign -d --entitlements :- "$WIDGET" 2>/dev/null > "$WIDGET_ENT"

SIGNED_APP_GROUP=$(plist_get "$APP_ENT" "com.apple.security.application-groups:0")
SIGNED_WIDGET_GROUP=$(plist_get "$WIDGET_ENT" "com.apple.security.application-groups:0")
[[ "$SIGNED_APP_GROUP" == "$APP_GROUP" ]] || {
  echo "Signed app App Group '$SIGNED_APP_GROUP' != '$APP_GROUP'" >&2
  exit 1
}
[[ "$SIGNED_WIDGET_GROUP" == "$APP_GROUP" ]] || {
  echo "Signed widget App Group '$SIGNED_WIDGET_GROUP' != '$APP_GROUP'" >&2
  exit 1
}

SIGNED_HK=$(plist_get "$APP_ENT" "com.apple.developer.healthkit")
[[ "$SIGNED_HK" == "true" ]] || {
  echo "Signed app missing com.apple.developer.healthkit=true (got '$SIGNED_HK')" >&2
  exit 1
}

SIGNED_HK_BG=$(plist_get "$APP_ENT" "com.apple.developer.healthkit.background-delivery")
[[ "$SIGNED_HK_BG" == "true" ]] || {
  echo "Signed app missing com.apple.developer.healthkit.background-delivery=true (got '$SIGNED_HK_BG')" >&2
  exit 1
}

codesign --verify --deep --strict "$APP"
# --deep skips Frameworks/ in an iOS bundle, and an app with an unsigned framework is killed at launch.
for framework in "$APP"/Frameworks/*.framework; do
  [[ -d "$framework" ]] || continue
  codesign --verify --strict "$framework" || { echo "Framework not signed: ${framework##*/}" >&2; exit 1; }
done

ASSETS_CAR="$APP/Assets.car"
[[ -f "$ASSETS_CAR" ]] || { echo "Assets.car missing: $ASSETS_CAR" >&2; exit 1; }
ASSETS_JSON="$STAGE/assets.json"
xcrun assetutil --info "$ASSETS_CAR" > "$ASSETS_JSON"

python3 - "$ASSETS_JSON" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    items = json.load(fh)

names = {it.get("Name") for it in items if isinstance(it, dict) and it.get("Name")}
for icon in ("AppIcon", "AppIcon-Navy"):
    if icon not in names:
        sys.exit(f"Missing icon '{icon}' in Assets.car")

pictures = {
    it.get("Name")
    for it in items
    if isinstance(it, dict)
    and it.get("AssetType") in ("Image", "Icon Image", "MultiSized Image")
    and it.get("Name")
}
if len(pictures) < 100:
    sys.exit(f"Expected at least 100 pictures in Assets.car, found {len(pictures)}")

print(f"Assets.car OK: icons=AppIcon,AppIcon-Navy pictures={len(pictures)}")
PY

APP_EXE=$(plist_get "$APP/Info.plist" CFBundleExecutable)
APP_BIN="$APP/$APP_EXE"
[[ -f "$APP_BIN" ]] || { echo "App executable missing: $APP_BIN" >&2; exit 1; }
SYM_COUNT=$({ xcrun nm "$APP_BIN" 2>/dev/null || true; } | wc -l | tr -d ' ')
if [[ "$SYM_COUNT" -ge 100000 ]]; then
  echo "App symbol table too large: $SYM_COUNT symbols (limit < 100000)" >&2
  exit 1
fi
echo "Symbols OK: $SYM_COUNT in $APP_EXE"
WIDGET_BIN="$WIDGET/$(plist_get "$WIDGET/Info.plist" CFBundleExecutable)"
echo "Widget symbols: $({ xcrun nm "$WIDGET_BIN" 2>/dev/null || true; } | wc -l | tr -d ' ')"

PACKED_HR=$(du -sh "$IPA" | awk '{print $1}')
PACKED_BYTES=$(stat -f%z "$IPA")
UNPACKED_HR=$(du -sh "$STAGE/Payload" | awk '{print $1}')
UNPACKED_BYTES=$(python3 -c '
import os, sys
total = 0
for root, _, files in os.walk(sys.argv[1]):
    for name in files:
        p = os.path.join(root, name)
        if not os.path.islink(p):
            total += os.path.getsize(p)
print(total)
' "$STAGE/Payload")

echo "Packed size:   $PACKED_HR ($PACKED_BYTES bytes)"
echo "Unpacked size: $UNPACKED_HR ($UNPACKED_BYTES bytes)"
echo "Top 10 largest files:"
python3 - "$STAGE/Payload" <<'PY'
import os
import sys

base = sys.argv[1]
entries = []
for root, _, files in os.walk(base):
    for name in files:
        p = os.path.join(root, name)
        if os.path.islink(p):
            continue
        entries.append((os.path.getsize(p), os.path.relpath(p, base)))
entries.sort(reverse=True)
for idx, (size, rel) in enumerate(entries[:10], 1):
    mb = size / (1024 * 1024)
    print(f"  {idx:2d}. {mb:7.2f} MB  ({size:>10d} B)  {rel}")
PY

echo "✓ check_pulsar_ipa passed for $IPA ($APP_ID $APP_VER ($APP_BUILD))"
