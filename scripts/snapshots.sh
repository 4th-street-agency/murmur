#!/bin/bash
# Draws the Mac app's screens to PNG without launching Murmur.
#
#   ./scripts/snapshots.sh [out-dir] [name-filter]
#
# Runs MurmurSnapshots with CFFIXED_USER_HOME set to a fresh temporary folder, so the
# settings file, the vault and the log it touches are throwaway copies seeded with sample
# notes. Your real vault and settings are never read or written. Nothing is shown on
# screen.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=${1:-"$PWD/.snapshots"}
ONLY=${2:-}
mkdir -p "$OUT"

xcodegen generate >/dev/null
DERIVED="$PWD/.build/snapshots"
xcodebuild -project Murmur.xcodeproj -scheme MurmurSnapshots -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "$DERIVED" build -quiet

HOME_DIR=$(mktemp -d)
trap 'rm -rf "$HOME_DIR"' EXIT
CFFIXED_USER_HOME="$HOME_DIR" SNAPSHOT_OUT="$OUT" SNAPSHOT_ONLY="$ONLY" \
    "$DERIVED/Build/Products/Debug/MurmurSnapshots.app/Contents/MacOS/MurmurSnapshots"
echo "Snapshots in $OUT"
