#!/usr/bin/env bash
# One run on a Mac: the native RunnerTests plus every App Store and in-app
# purchase review screenshot, from a single simulator build of the app.
#
# Needs the simulator core (SIM_ONLY=1 SIM_ARCHS=arm64 bash tool/ios/build_ios_core.sh)
# and `flutter pub get`. No signing, no upload.
#
#   build/store-screenshots/iphone-1320x2868/*.png  store pages 1-4 + iap-*-review-en.png
#   build/store-screenshots/ipad-2064x2752/*.png    store pages 1-4
#   build/store-screenshots/logs/                   xcodebuild logs and the Dart result
#
# SIM_IOS=26.2 picks that iOS runtime instead of the newest one. The iOS 26.5
# simulator rejects every SKTestSession setting when xcodebuild runs from the
# command line (SKInternalErrorDomain Code=3), so a test purchase never returns.
#
# CHECK=step-viewer takes pictures of the STEP viewer instead, for review and not
# for the store, on an iPhone, the smallest supported iPhone with large text, and
# an iPad: build/store-screenshots/step-*/*.png. RunnerTests run in both cases.
#
# CHECK=step-store takes the store pictures of the STEP viewer, in both languages:
#   build/store-screenshots/{iphone-1320x2868,ipad-2064x2752}/{en,zh}-*.png
# and, for review only, the home page on the smallest iPhone with large text: step-home/.
#
# How it works: the app is built with integration_test/store_screenshots_test.dart
# as entry point. That test drives the real pages and drops <name>.request into
# $SHOTS; this script answers with a real simulator screenshot.
# Bash 3.2 (macOS default) compatible; test_store_screenshots.py runs it on Linux with mocks.
set -euo pipefail
cd "$(dirname "$0")/../.."

SHOTS="${SHOTS:-/tmp/stl2stp-shots}"  # the Dart and Swift sides use this fixed path
OUT="$PWD/build/store-screenshots"
LOGS="$OUT/logs"
DERIVED="$PWD/build/screenshots-derived-data"
rm -rf "$OUT"
mkdir -p "$LOGS"

server=""
stop_server() {
  if [ -n "$server" ]; then
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
    server=""
  fi
}
trap 'stop_server; rm -rf "$SHOTS"' EXIT

# First model name that exists, on SIM_IOS or else the newest iOS runtime that has it.
find_simulator() {
  xcrun simctl list devices available -j | python3 -c '
import json, os, re, sys
wanted = os.environ.get("SIM_IOS", "")
devices = json.load(sys.stdin)["devices"]
found = []
for runtime, entries in devices.items():
    if "SimRuntime.iOS" not in runtime:
        continue
    version = [int(n) for n in re.findall("[0-9]+", runtime.rsplit("iOS", 1)[-1])]
    if wanted and version[:2] != [int(n) for n in wanted.split(".")][:2]:
        continue
    for d in entries:
        for rank, prefix in enumerate(sys.argv[1:]):
            if d["name"].startswith(prefix):
                found.append((version, -rank, d["udid"], d["name"]))
if not found:
    sys.exit("No simulator named " + " / ".join(sys.argv[1:]) + (" on iOS " + wanted if wanted else ""))
best = max(found)
print(best[2])
print("Using", best[3], best[2], "iOS", ".".join(map(str, best[0])), file=sys.stderr)
' "$@"
}

# The smallest iPhone that the current iOS runs on; made here if it is missing.
small_simulator() {
  local runtime
  runtime="$(xcrun simctl list runtimes available -j | python3 -c '
import json, os, sys
wanted = os.environ.get("SIM_IOS", "")
found = [r for r in json.load(sys.stdin)["runtimes"] if "SimRuntime.iOS" in r["identifier"] and r["version"].startswith(wanted)]
print(max(found, key=lambda r: [int(n) for n in r["version"].split(".")])["identifier"])')"
  xcrun simctl create "STEP small" com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation "$runtime"
}

boot() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b
  xcrun simctl ui "$1" appearance light || true
  xcrun simctl status_bar "$1" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
}

# Answers screenshot requests until it is killed. A failed capture is retried;
# the Dart side gives up after a minute.
serve_requests() {
  local request name
  while :; do
    for request in "$SHOTS"/*.request; do
      [ -e "$request" ] || continue
      name="$(basename "$request" .request)"
      if xcrun simctl io "$1" screenshot --type=png --mask=ignored "$2/$name.png" 2>>"$LOGS/simctl.log"; then
        rm -f "$request"
      fi
    done
    sleep 0.2
  done
}

xcode_test() { # udid log seconds-per-test selection...
  local udid="$1" log="$2" limit="$3"
  shift 3
  # Parallel testing would run on cloned simulators, not on the one we photograph.
  xcodebuild test-without-building -workspace ios/Runner.xcworkspace -scheme Runner \
    -configuration Debug -sdk iphonesimulator -destination "id=$udid" -derivedDataPath "$DERIVED" \
    -parallel-testing-enabled NO -test-timeouts-enabled YES \
    -default-test-execution-time-allowance "$limit" -maximum-test-execution-time-allowance "$limit" \
    -testLanguage en -testRegion US "$@" >"$LOGS/$log" 2>&1 </dev/null
}

show_failure() {
  echo "--- $1"
  grep -E "error:|failed|Failing tests" "$LOGS/$1" | head -30 || true
  tail -15 "$LOGS/$1"
}

take_screenshots() { # folder width height udid mode
  local folder="$1" width="$2" height="$3" udid="$4" mode="$5" attempt ok name
  local names="en-01-result en-02-preview en-03-settings en-04-share zh-01-result zh-02-preview zh-03-settings"
  if [ "$mode" = viewer ]; then
    names=""
    for name in 1-assembly 2-part-and-list 3-only-this-part 4-same-size 5-home; do names="$names en-$name zh-$name"; done
  fi
  if [ "$mode" = iap ]; then names="$names iap-tip-review-en iap-pro-review-en"; fi
  for attempt in 1 2; do
    # The second attempt starts from nothing, so a stale picture can never pass.
    rm -rf "$SHOTS" "${OUT:?}/$folder"
    mkdir -p "$SHOTS/in" "$OUT/$folder"
    python3 tool/ios/sample_gear.py "$SHOTS/in/gear.stl"
    if [ "$mode" = viewer ]; then cp ../core/tests/step/data/winch.step "$SHOTS/in/"; fi
    printf '%s' "$mode" >"$SHOTS/enabled"
    serve_requests "$udid" "$OUT/$folder" &
    server=$!
    ok=1
    xcode_test "$udid" "$folder-attempt$attempt.log" 1800 -only-testing:RunnerTests/StoreScreenshotsTests || ok=0
    stop_server
    cp "$SHOTS/result.txt" "$LOGS/$folder-attempt$attempt-result.txt" 2>/dev/null || true
    for name in $names; do
      if [ ! -s "$OUT/$folder/$name.png" ]; then
        echo "Missing $folder/$name.png"
        ok=0
      fi
    done
    if [ "$ok" = 1 ]; then break; fi
    show_failure "$folder-attempt$attempt.log"
  done
  # Keep whatever was taken usable, even if one page failed.
  if ls "$OUT/$folder"/*.png >/dev/null 2>&1; then
    xcrun --sdk macosx swift tool/ios/finish_screenshots.swift "$width" "$height" "$OUT/$folder"/*.png || ok=0
  fi
  [ "$ok" = 1 ]
}

# One device, one start of the app. The Dart side checks the viewer and asks for pictures.
step_pictures() { # device udid
  local device="$1" udid="$2" ok=1
  rm -rf "$SHOTS" "${OUT:?}/step-$device"
  mkdir -p "$SHOTS/in" "$OUT/step-$device"
  cp ../core/tests/step/data/*.step "$SHOTS/in/"
  python3 tool/ios/sample_gear.py "$SHOTS/in/gear.stl"
  printf '%s' "$device" >"$SHOTS/enabled"
  serve_requests "$udid" "$OUT/step-$device" &
  server=$!
  xcode_test "$udid" "step-$device.log" 1800 -only-testing:RunnerTests/StoreScreenshotsTests || ok=0
  stop_server
  cp "$SHOTS/result.txt" "$LOGS/step-$device-result.txt" 2>/dev/null || true
  cp "$SHOTS/measurements.txt" "$LOGS/step-$device-measurements.txt" 2>/dev/null || true
  cat "$SHOTS/result.txt" "$SHOTS/measurements.txt" 2>/dev/null || true
  [ "$ok" = 1 ] || show_failure "step-$device.log"
  [ "$ok" = 1 ]
}

# Hands files to the app through iOS itself: one starts it, one finds it in the
# background. Only reported: whether simctl can open a file depends on the simulator.
cold_open() { # udid
  local udid="$1" waited=0 result="iOS did not open the file"
  rm -rf "$SHOTS" "${OUT:?}/step-open"
  mkdir -p "$SHOTS/in" "$OUT/step-open"
  cp ../core/tests/step/data/winch.step "$SHOTS/in/Cold.STP"
  cp ../core/tests/step/data/gear.step "$SHOTS/in/Warm.step"
  printf cold >"$SHOTS/enabled"
  serve_requests "$udid" "$OUT/step-open" &
  server=$!
  xcrun simctl terminate "$udid" com.stl2stp.stl2stpApp 2>>"$LOGS/simctl.log" || true
  if xcrun simctl openurl "$udid" "file://$SHOTS/in/Cold.STP" 2>>"$LOGS/simctl.log"; then
    while [ ! -e "$SHOTS/cold-ok" ] && [ ! -e "$SHOTS/result.txt" ] && [ "$waited" -lt 150 ]; do
      sleep 1
      waited=$((waited + 1))
    done
    if [ -e "$SHOTS/cold-ok" ]; then
      result="started by the file"
      xcrun simctl launch "$udid" com.apple.Preferences >>"$LOGS/simctl.log" 2>&1 || true
      xcrun simctl openurl "$udid" "file://$SHOTS/in/Warm.step" 2>>"$LOGS/simctl.log" || true
      waited=0
      while [ ! -e "$SHOTS/result.txt" ] && [ "$waited" -lt 90 ]; do
        sleep 1
        waited=$((waited + 1))
      done
      if [ "$(cat "$SHOTS/result.txt" 2>/dev/null)" = ok ]; then result="$result, and opened from the background"; fi
    fi
  fi
  stop_server
  xcrun simctl io "$udid" screenshot --type=png "$OUT/step-open/last.png" 2>>"$LOGS/simctl.log" || true
  echo "Files opened by iOS: $result"
  cat "$SHOTS/result.txt" 2>/dev/null || true
}

entry=integration_test/store_screenshots_test.dart
if [ "${CHECK:-screenshots}" = step-viewer ]; then entry=integration_test/step_viewer_test.dart; fi
iphone_mode=iap ipad_mode=store
if [ "${CHECK:-screenshots}" = step-store ]; then
  entry=integration_test/step_store_screenshots_test.dart
  iphone_mode=viewer ipad_mode=viewer
fi

iphone="$(find_simulator 'iPhone 17 Pro Max' 'iPhone 16 Pro Max')"
ipad="$(find_simulator 'iPad Pro 13-inch')"

flutter build ios --config-only --simulator --debug -t "$entry"
echo "Building the app and RunnerTests once..."
xcodebuild build-for-testing -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug \
  -sdk iphonesimulator -destination "id=$iphone" -derivedDataPath "$DERIVED" >"$LOGS/build.log" 2>&1 </dev/null ||
  { show_failure build.log; exit 1; }

failed=""
rm -rf "$SHOTS"  # no "enabled" file: the Dart side stays idle and the screenshot test is skipped
boot "$iphone"
echo "RunnerTests..."
xcode_test "$iphone" runner-tests.log 120 -only-testing:RunnerTests ||
  { failed="$failed RunnerTests"; show_failure runner-tests.log; }
grep -E "Executed [0-9]+ test|Test Suite 'All tests'|Test run with" "$LOGS/runner-tests.log" || true

if [ "${CHECK:-screenshots}" = step-viewer ]; then
  step_pictures iphone "$iphone" || failed="$failed step-iphone"
  cold_open "$iphone"
  xcrun simctl shutdown "$iphone" || true
  small="$(small_simulator)"
  boot "$small"
  xcrun simctl ui "$small" content_size accessibility-large
  step_pictures small "$small" || failed="$failed step-small"
  xcrun simctl shutdown "$small" || true
  boot "$ipad"
  step_pictures ipad "$ipad" || failed="$failed step-ipad"
  xcrun simctl shutdown "$ipad" || true
  if [ -n "$failed" ]; then
    echo "FAILED:$failed (pictures that were taken are still in $OUT)" >&2
    exit 1
  fi
  echo "All RunnerTests passed and the STEP viewer was checked on three devices."
  exit 0
fi

echo "iPhone screenshots..."
take_screenshots iphone-1320x2868 1320 2868 "$iphone" "$iphone_mode" || failed="$failed iPhone-screenshots"
xcrun simctl shutdown "$iphone" || true

echo "iPad screenshots..."
boot "$ipad"
take_screenshots ipad-2064x2752 2064 2752 "$ipad" "$ipad_mode" || failed="$failed iPad-screenshots"
xcrun simctl shutdown "$ipad" || true

if [ "${CHECK:-screenshots}" = step-store ]; then
  small="$(small_simulator)"
  boot "$small"
  xcrun simctl ui "$small" content_size accessibility-large
  step_pictures home "$small" || failed="$failed step-home"
  xcrun simctl shutdown "$small" || true
fi

if [ -n "$failed" ]; then
  echo "FAILED:$failed (pictures that were taken are still in $OUT)" >&2
  exit 1
fi
echo "All RunnerTests passed and all screenshots were taken."
