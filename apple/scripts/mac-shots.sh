#!/usr/bin/env bash
# Takes pictures of the Mac app's main screens into build/mac-<look>. Needs a logged-in Mac. Usage: mac-shots.sh light|dark [language]
set -euo pipefail
cd "$(dirname "$0")/.."
LOOK="$1"; OUT="build/mac-$LOOK"; APP="$(scripts/mac.sh | tail -1)"
rm -rf "$OUT"; mkdir -p "$OUT"
for tour in full small; do
  rm -f build/mac-tour.txt
  open -n -W --env X2VE_TOUR=$tour --stdout "$PWD/build/mac-tour.txt" "$APP" --args \
    -appearance "$LOOK" -AppleLanguages "(${2:-zh-Hans})" -account "" -blocked "()" -ApplePersistenceIgnoreState YES
  grep '^SHOT ' build/mac-tour.txt | while read -r _ name data; do printf '%s' "$data" | base64 -d > "$OUT/$name.png"; done
done
ls "$OUT"
