#!/usr/bin/env bash
# Side-by-side screenshots of the same page on the iOS simulator and the Android emulator.
#
# Both apps must already be installed and a simulator and an emulator must be running: this script installs,
# builds, uninstalls and resets nothing. Each page is opened from a cold start through the debug-only start
# route both apps read (iOS `--demo-tab` / `--demo-route`, Android Intent extras `demo_tab` / `demo_route`),
# photographed on each device, and the pair is written next to each other to artifacts/parity/<name>.png.
#
# Usage: Tools/parity_shots.sh [--pages "tab:today goals ..." | --tier core|extended|all | --routes "..."]
#          [--appearance light|dark|both] [--udid UDID] [--bundle BUNDLE_ID] [--package ANDROID_APPLICATION_ID]
#          [--activity CLASS] [--wait SECONDS] [--out DIR] [--list]
#
# --pages and --tier take page ids from docs/fork/pages.json, which knows how each platform opens a page (the
# names differ for some: "settings" is the You page on iOS and the Settings hub on Android). Only pages that
# open on both platforms are photographed. --routes keeps the old form: "tab:<name>" or "route:<name>", the
# same name sent to both apps. Output files are named after the page folder (tab_today.png, goals.png), with
# -dark appended for the dark pass. The screen review (Tools/screens, .claude/skills/screen-review) covers
# every page with scrolling; this script is the quick side-by-side look.
set -euo pipefail

# Page ids from docs/fork/pages.json; Tools/test_parity_shots.py checks they open on both platforms.
DEFAULT_PAGES="tab:today tab:health tab:sleep tab:training tab:nutrition insights trends goals sub-applehealth settings-hub you ageless forgecycle weight energy stress"

UDID="6CA5E90A-C0CC-4208-B35C-EE3FE1DE70C2"
# The iOS bundle id follows BUNDLE_ID_PREFIX (project.yml): the private prefix from the ignored
# Config/BundleIdSecrets.xcconfig when it exists, else the committed default.
PREFIX="com.noopapp"
SECRETS="$(cd "$(dirname "$0")/.." && pwd)/Config/BundleIdSecrets.xcconfig"
if [ -f "$SECRETS" ]; then
  P="$(sed -n 's/^[[:space:]]*BUNDLE_ID_PREFIX[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p' "$SECRETS" | tail -1)"
  [ -n "$P" ] && PREFIX="$P"
fi
BUNDLE="$PREFIX.rhova"
PACKAGE="io.github.dx23876.noop.debug"
ACTIVITY="com.noop.ui.MainActivity"
WAIT=6
APPEARANCE="light"
ITEMS=""
PAGES=""
TIER=""
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
OUT="$ROOT/artifacts/parity"

# One line per page: folder, iOS launch arguments, Android am-start extras (tab-separated), from the registry.
pairs() {
  (cd "$HERE" && python3 -m screens.registry --pairs "$@")
}

while [ $# -gt 0 ]; do
  case "$1" in
    --routes) ITEMS="$2"; shift 2 ;;
    --pages) PAGES="$2"; shift 2 ;;
    --tier) TIER="$2"; shift 2 ;;
    --appearance) APPEARANCE="$2"; shift 2 ;;
    --udid) UDID="$2"; shift 2 ;;
    --bundle) BUNDLE="$2"; shift 2 ;;
    --package) PACKAGE="$2"; shift 2 ;;
    --activity) ACTIVITY="$2"; shift 2 ;;
    --wait) WAIT="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --list) pairs --ids "$DEFAULT_PAGES" | cut -f1; exit 0 ;;
    -h|--help) sed -n 2,19p "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
case "$APPEARANCE" in light|dark|both) ;; *) echo "--appearance must be light, dark or both" >&2; exit 2 ;; esac

# --- devices -----------------------------------------------------------------------------------------------
ADB="$(command -v adb || true)"
for c in "${ANDROID_HOME:-}/platform-tools/adb" "$HOME/Library/Android/sdk/platform-tools/adb"; do
  [ -n "$ADB" ] || { [ -x "$c" ] && ADB="$c"; } || true
done
if ! xcrun simctl list devices booted 2>/dev/null | grep -q "$UDID"; then
  echo "No booted iOS simulator with UDID $UDID. Boot it first (or pass --udid)." >&2; exit 1
fi
if [ -z "$ADB" ]; then echo "adb not found (set ANDROID_HOME or put adb on PATH)." >&2; exit 1; fi
if ! "$ADB" devices | awk 'NR>1 && $2=="device"{f=1} END{exit !f}'; then
  echo "No running Android emulator or device (adb devices lists none). Start one first." >&2; exit 1
fi
if ! xcrun simctl get_app_container "$UDID" "$BUNDLE" >/dev/null 2>&1; then
  echo "iOS app $BUNDLE is not installed on $UDID." >&2; exit 1
fi
if ! "$ADB" shell pm list packages "$PACKAGE" | grep -q "package:$PACKAGE\$"; then
  echo "Android app $PACKAGE is not installed on the running device (use --package)." >&2; exit 1
fi

mkdir -p "$OUT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# The plan: one line per page, "folder<TAB>iOS arguments<TAB>Android extras".
if [ -n "$ITEMS" ]; then
  PLAN=""
  for item in $ITEMS; do
    case "$item" in
      tab:*) name="${item#tab:}"; PLAN+="tab-$name"$'\t'"--demo-seed --demo-tab $name"$'\t'"--es demo_tab $name"$'\n' ;;
      route:*) name="${item#route:}"; PLAN+="$name"$'\t'"--demo-seed --demo-route $name"$'\t'"--es demo_route $name"$'\n' ;;
      *) PLAN+="$item"$'\t'"--demo-seed --demo-route $item"$'\t'"--es demo_route $item"$'\n' ;;
    esac
  done
elif [ -n "$TIER" ]; then
  PLAN="$(pairs --tier "$TIER")"
else
  PLAN="$(pairs --ids "${PAGES:-$DEFAULT_PAGES}")"
fi
[ -n "$PLAN" ] || { echo "no page opens on both platforms in this selection" >&2; exit 1; }

shoot_pass() {
  local suffix="$1" base ios android
  while IFS=$'\t' read -r base ios android; do
    [ -n "$base" ] || continue
    echo "[$base$suffix]"
    # Word splitting is wanted here: both fields are space-separated argument lists without spaces inside.
    # shellcheck disable=SC2086
    # Every device command reads /dev/null: adb would otherwise swallow the rest of the plan from stdin.
    xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE" $ios >/dev/null </dev/null
    # -S stops the app first, so the start route is read on a cold start.
    # shellcheck disable=SC2086
    "$ADB" shell am start -S -W -n "$PACKAGE/$ACTIVITY" $android >/dev/null </dev/null
    sleep "$WAIT"
    xcrun simctl io "$UDID" screenshot "$TMP/ios.png" >/dev/null 2>&1 </dev/null
    "$ADB" exec-out screencap -p > "$TMP/android.png" </dev/null
    python3 -I "$HERE/parity_compose.py" "$TMP/ios.png" "$TMP/android.png" "$OUT/$base$suffix.png"
  done <<< "$PLAN"
}

if [ "$APPEARANCE" = light ] || [ "$APPEARANCE" = both ]; then
  if [ "$APPEARANCE" = both ]; then
    xcrun simctl ui "$UDID" appearance light >/dev/null
    "$ADB" shell cmd uimode night no >/dev/null
  fi
  shoot_pass ""
fi
if [ "$APPEARANCE" = dark ] || [ "$APPEARANCE" = both ]; then
  xcrun simctl ui "$UDID" appearance dark >/dev/null
  "$ADB" shell cmd uimode night yes >/dev/null
  shoot_pass "-dark"
fi
echo "Written to $OUT"
