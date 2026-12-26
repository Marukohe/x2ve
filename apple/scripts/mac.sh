#!/usr/bin/env bash
# Builds the Mac app on the Mac, signed for that Mac only. Usage: mac.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"; mkdir -p build
# Under its own name, a test build does not ask to use the data of an installed x2ve, which nobody can allow on a locked Mac.
ID=""; [ "$CONFIG" = Release ] || ID=com.marukohe.x2ve.debug
xcodebuild -project X2VE.xcodeproj -scheme X2VE -configuration "$CONFIG" -destination 'platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath build/dd CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual ${ID:+PRODUCT_BUNDLE_IDENTIFIER=$ID} build > build/mac.txt 2>&1 \
  || { grep -E 'error:' build/mac.txt | sort -u | head -20; exit 1; }
echo "$PWD/build/dd/Build/Products/$CONFIG-maccatalyst/x2ve.app"
