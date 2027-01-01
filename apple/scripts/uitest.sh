#!/usr/bin/env bash
# Runs the UI tests on the Mac and exports screenshots. Usage: [ONLY=TestClass] [DEVICE=simulator MODEL=type] uitest.sh light|dark
# Runs as parallel testing so Xcode clones a separate simulator and leaves this one alone.
set -euo pipefail
cd "$(dirname "$0")/.."
LOOK="$1"
DEVICE="${DEVICE:-x2ve-test}"
mkdir -p build
# Not grep -q: it stops reading early, which pipefail takes for "not found", and a second simulator of that name breaks the run.
xcrun simctl list devices | grep "$DEVICE (" >/dev/null || xcrun simctl create "$DEVICE" "${MODEL:-iPhone 17}" >/dev/null
rm -rf build/ui.xcresult "build/ui-$LOOK"
python3 scripts/mock-v2ex.py build/v2ex.jsonl >/dev/null 2>&1 & MOCK=$!
trap 'kill $MOCK' EXIT
STATUS=0
TEST_RUNNER_LOOK="$LOOK" xcodebuild test ${ONLY:+-only-testing:X2VEUITests/$ONLY} \
  -project X2VE.xcodeproj -scheme X2VE -destination "platform=iOS Simulator,name=$DEVICE" \
  -parallel-testing-enabled YES -parallel-testing-worker-count 1 \
  -collect-test-diagnostics never -test-timeouts-enabled YES -maximum-test-execution-time-allowance 180 \
  -derivedDataPath build/dd -resultBundlePath build/ui.xcresult >build/ui.txt 2>&1 || STATUS=$?
grep -E "error:|Test [Cc]ase.*(passed|failed)|TEST (SUCCEEDED|FAILED)" build/ui.txt | sort -u | cut -c1-300 || true
# Shows whether IdleCount.swift had something to do in the app, or no longer works.
rm -rf build/ui-output
xcrun xcresulttool export diagnostics --path build/ui.xcresult --output-path build/ui-output >/dev/null 2>&1 || true
grep -rhoE --include='StandardOutputAndStandardError-*' "IdleCount: .*" build/ui-output | sort | uniq -c || true
rm -rf build/ui-output  # Hundreds of MB
xcrun xcresulttool export attachments --path build/ui.xcresult --output-path "build/ui-$LOOK" >/dev/null 2>&1 || true
exit $STATUS
