#!/usr/bin/env bash
# Measures how long the main thread is busy while scrolling and moving between screens. Run on the Mac through remote.sh.
# Usage: [DEVICE=simulator MODEL=type] perf.sh <label> [runs]. On an iPad it resizes the sidebar instead. Prints the median of the runs; a Release build, so numbers mean something.
set -euo pipefail
cd "$(dirname "$0")/.."
LABEL="$1"; RUNS="${2:-3}"
DEVICE="${DEVICE:-x2ve-perf}" APP=com.marukohe.x2ve
OUT="$PWD/build/perf/$LABEL"
xcrun simctl list devices | grep "$DEVICE (" >/dev/null || xcrun simctl create "$DEVICE" "${MODEL:-iPhone 17 Pro Max}" >/dev/null
rm -rf "$OUT"; mkdir -p "$OUT"
xcodebuild -project X2VE.xcodeproj -scheme X2VE -configuration Release -destination "platform=iOS Simulator,name=$DEVICE" \
  -derivedDataPath build/dd-perf SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG" ONLY_ACTIVE_ARCH=YES build >build/perf.txt 2>&1 \
  || { grep -E "error:" build/perf.txt | sort -u | cut -c1-300; exit 1; }
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" >/dev/null
if [[ "$DEVICE" == *ipad* ]]; then
  # Upright, the sidebar is hidden.
  TEST_RUNNER_TURN=1 xcodebuild test -only-testing:X2VEUITests/TurnTests -project X2VE.xcodeproj -scheme X2VE \
    -destination "platform=iOS Simulator,name=$DEVICE" -parallel-testing-enabled NO -derivedDataPath build/dd >build/turn.txt 2>&1 \
    || { grep -E "error:" build/turn.txt | sort -u | cut -c1-300; exit 1; }
fi
python3 scripts/mock-v2ex.py build/perf.jsonl >/dev/null 2>&1 & MOCK=$!
trap 'kill $MOCK' EXIT
for run in $(seq 1 "$RUNS"); do
  # A new install each time, so every run starts without caches.
  xcrun simctl uninstall "$DEVICE" $APP 2>/dev/null || true
  xcrun simctl install "$DEVICE" build/dd-perf/Build/Products/Release-iphonesimulator/x2ve.app
  SIMCTL_CHILD_X2VE_HOST=http://127.0.0.1:8378 SIMCTL_CHILD_X2VE_PERF=perf.json \
    xcrun simctl launch "$DEVICE" $APP -AppleLanguages "(zh-Hans)" >/dev/null
  FILE="$(xcrun simctl get_app_container "$DEVICE" $APP data)/Documents/perf.json"
  for _ in $(seq 1 120); do [ -f "$FILE" ] && break; sleep 1; done
  cp "$FILE" "$OUT/$run.json"
done
python3 - "$OUT" <<'P'
import glob, json, statistics, sys
runs = [json.load(open(f)) for f in sorted(glob.glob(sys.argv[1] + "/*.json"))]
print(f"{'median, ms':20}{'worst':>8}{'busy':>8}{'>8.3':>6}{'>16.7':>6}{'lost':>8}")
for rows in zip(*runs):
    m = lambda key: statistics.median(r[key] for r in rows)
    print(f"{rows[0]['name']:20}{m('worst'):8.1f}{m('busy'):8.0f}{m('over8'):6.0f}{m('over16'):6.0f}{m('lost'):8.0f}")
P
