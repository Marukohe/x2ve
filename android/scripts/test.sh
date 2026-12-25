#!/bin/bash
# Runs the interface tests on the connected device or emulator against a fake V2EX. Extra arguments go to Gradle.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG=$(mktemp)
python3 ../apple/scripts/mock-v2ex.py "$LOG" & MOCK=$!
trap 'kill $MOCK; rm -f "$LOG"' EXIT
ADB="$ANDROID_HOME/platform-tools/adb"
"$ADB" reverse tcp:8378 tcp:8378
"$ADB" shell settings put secure show_ime_with_hard_keyboard 1  # Emulators count as having a keyboard
./gradlew :app:connectedDebugAndroidTest "$@"
