#!/usr/bin/env bash
# local-tests.sh — run the checks no CI runs on a push, and record that they passed for this tree.
#
# `app-build.yml` runs only before a release and `swift-packages.yml` only before a release or on
# dispatch (decisions 2026-09-30 and 2026-10-10: macOS runner cost, and GitHub paused the fork's Actions
# on 2026-10-08). Between releases the StrandTests and the package tests ran only when someone
# remembered to. This script runs what a push to main changes, and `.githooks/pre-push` refuses such a
# push unless this script passed on exactly the tree being pushed, with every leg that tree needs.
#
#   Tools/local-tests.sh            # against origin/main
#   Tools/local-tests.sh <base>     # against another base, e.g. HEAD~3
#
# What runs is decided by Tools/local_tests_select.py (the same resolver the pre-push hook asks), from
# the files that define it rather than from a list kept here:
#   packages   `swift test` in every changed package AND every package that depends on it (read from the
#              Package.swift files), including Tools/ packages with tests. Packages/NoopCoreJNI also runs
#              when an app file linked into it (Sources/NoopCore/Shared, its StrandTests links) changes.
#   app        macOS `Strand` StrandTests + iOS `NOOPiOS` NOOPiOSTests on one named simulator, for the
#              paths app-build.yml watches (a package change counts when the apps link that package).
#   android    Gradle debug builds of both flavours + unit tests, for the paths android.yml watches.
# `Tools/local_tests_select.py --base <base> --format explain` prints the selection and why.
#
# The iOS simulator is named, never generic (docs/fork/AGENT_RULES.md): NOOP_IOS_SIMULATOR, default
# "iPhone 17 Pro". It must exist (`xcrun simctl list devices available`).
#
# The stamp is the tree hash of HEAD plus the legs that ran, so the working tree must be clean: a passing
# run over uncommitted edits says nothing about the commit being pushed. Stamps live in the shared git
# dir, one per line: `<tree> <UTC time> <leg> <leg> ...`.
set -euo pipefail

BASE="${1:-origin/main}"
ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "local-tests: the working tree has uncommitted changes; commit first so the stamp means something." >&2
  exit 1
fi

TREE="$(git rev-parse 'HEAD^{tree}')"

# Sets APP=0|1, ANDROID=0|1 and the PACKAGES array (repo-relative package folders, dependencies first).
SELECTION="$(python3 Tools/local_tests_select.py --base "$BASE" --head HEAD --format shell)"
eval "$SELECTION"
python3 Tools/local_tests_select.py --base "$BASE" --head HEAD --format explain | sed 's/^/local-tests: /'

if [ "$APP" = 0 ] && [ "$ANDROID" = 0 ] && [ "${#PACKAGES[@]}" = 0 ]; then
  echo "local-tests: no stamp needed since $BASE."
  exit 0
fi

DERIVED="${NOOP_LOCAL_TESTS_DERIVED:-$ROOT/build/local-tests}"
IOS_SIMULATOR="${NOOP_IOS_SIMULATOR:-iPhone 17 Pro}"
RAN=()

# Fail before any long build, not after the packages ran for twenty minutes.
if [ "$APP" = 1 ] && ! xcrun simctl list devices available 2>/dev/null |
    sed -E 's/^[[:space:]]+//; s/ \([0-9A-Fa-f-]{36}\).*$//' | grep -qxF "$IOS_SIMULATOR"; then
  echo "local-tests: no available iOS simulator named \"$IOS_SIMULATOR\" (xcrun simctl list devices available)." >&2
  echo "local-tests: create it, or set NOOP_IOS_SIMULATOR to one that exists." >&2
  exit 1
fi

for pkg in "${PACKAGES[@]-}"; do
  [ -n "$pkg" ] || continue
  echo "local-tests: swift test in $pkg"
  (cd "$pkg" && swift test)
  RAN+=("pkg:$pkg")
done

if [ "$APP" = 1 ]; then
  echo "local-tests: xcodegen generate"
  xcodegen generate >/dev/null
  echo "local-tests: macOS Strand + StrandTests"
  xcodebuild -project Strand.xcodeproj -scheme Strand -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED/mac" CODE_SIGNING_ALLOWED=NO test -quiet
  # NOOPiOSTests (the Apple Health write-back guards among them) ran nowhere while this leg only built
  # (I18N_CI_PLAN T4). The scheme runs them in German (project.yml), the one suite that does.
  echo "local-tests: iOS NOOPiOS + NOOPiOSTests on \"$IOS_SIMULATOR\""
  IOS_LOG="$DERIVED/ios-test.log"
  mkdir -p "$DERIVED"
  xcodebuild -project Strand.xcodeproj -scheme NOOPiOS \
    -destination "platform=iOS Simulator,name=$IOS_SIMULATOR" \
    -derivedDataPath "$DERIVED/ios" CODE_SIGNING_ALLOWED=NO test -quiet 2>&1 | tee "$IOS_LOG"
  # The app ships to iOS 17, but Swift only warns about a newer-OS conformance (EnumeratedSequence as a
  # collection, TupleContent as a View): that compiles and then crashes on iOS 17/18 (Settings, 12.0.1).
  # An incremental build re-reports only recompiled files, so this sees new sites, not old ones.
  if grep -E "warning: .*(is only available in iOS|does not implement 'buildLimitedAvailability')" "$IOS_LOG" >&2; then
    echo "local-tests: the iOS build uses an API newer than the iOS 17 deployment target (above); gate or replace it." >&2
    exit 1
  fi
  RAN+=("app")
fi

if [ "$ANDROID" = 1 ]; then
  echo "local-tests: Android full and demo debug builds + unit tests"
  export JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 17)}"
  export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
  # One flavour per invocation, as in android.yml: both compiling beside each other filled the Kotlin daemon's 6 GB
  # on 2026-12-23, and it then collected garbage for 46 minutes instead of failing. The unit tests are their own
  # invocation too: in one, their task can be configured before the Room schema snapshot it reads exists on a fresh
  # build directory. `--stop` afterwards, whatever the outcome: the
  # Kotlin daemon alone holds up to 6 GB (AGENT_RULES, resources).
  status=0
  (cd android && ./gradlew --quiet assembleFullDebug assembleFullDebugAndroidTest &&
    ./gradlew --quiet assembleDemoDebug &&
    python3 swift-core/check-apk-resources.py app/build/outputs/apk/full/debug/*.apk app/build/outputs/apk/demo/debug/*.apk &&
    ./gradlew --quiet testFullDebugUnitTest) || status=$?
  (cd android && ./gradlew --quiet --stop) || true
  [ "$status" = 0 ] || exit "$status"
  RAN+=("android")
fi

# Builds rewrite the String Catalogs; a stamp over a tree the build itself changed would be a lie.
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "local-tests: the build changed tracked files (String Catalogs?); restore them and run again:" >&2
  git status --short --untracked-files=no >&2
  exit 1
fi

STAMPS="$(git rev-parse --git-common-dir)/noop-local-tests"
printf '%s %s %s\n' "$TREE" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${RAN[*]}" >> "$STAMPS"
echo "local-tests: passed (${RAN[*]}); stamped tree ${TREE:0:9}."
