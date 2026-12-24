#!/usr/bin/env bash
# Syncs to the Mac named by MAC_BUILD_HOST and runs a command there, for example: scripts/remote.sh 'cd apple/X2VEKit && swift test'
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="${MAC_BUILD_HOST:?Set MAC_BUILD_HOST to a Mac that ssh can reach}"
DIR="${MAC_BUILD_DIR:-x2ve}"  # Relative to the home directory there
ssh "$HOST" "mkdir -p ~/$DIR"
rsync -a --delete --exclude=.git --exclude=.build --exclude=build --exclude=dist --exclude=xcuserdata --exclude=project.xcworkspace --exclude=Package.resolved "$ROOT/" "$HOST:$DIR/"
ssh "$HOST" "cd ~/$DIR && $1"
