#!/usr/bin/env bash
# Builds on the Mac, installs in the simulator and takes screenshots. Usage: shots.sh DEVICE APPEARANCE ROUTE...
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE="$1"; LOOK="$2"; shift 2
mkdir -p build/shots
if ! xcodebuild -project X2VE.xcodeproj -scheme X2VE -configuration Debug -destination "platform=iOS Simulator,name=$DEVICE" \
  -derivedDataPath build/dd build >build/log.txt 2>&1; then
  grep -E "error:" build/log.txt | sort -u | cut -c1-300
  exit 1
fi
grep -E "X2VE/.*warning:" build/log.txt | sort -u | cut -c1-300 || true
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" >/dev/null
xcrun simctl ui "$DEVICE" appearance "$LOOK"
xcrun simctl install "$DEVICE" build/dd/Build/Products/Debug-iphonesimulator/x2ve.app
for route in "$@"; do
  SIMCTL_CHILD_X2VE_ROUTE="$route" xcrun simctl launch --terminate-running-process "$DEVICE" com.marukohe.x2ve >/dev/null
  sleep "${WAIT:-7}"
  xcrun simctl io "$DEVICE" screenshot "build/shots/$LOOK-${route//\//-}.png" >/dev/null 2>&1
done
