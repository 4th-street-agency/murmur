#!/bin/bash
# Checks a built iPhone app against the things App Store Connect refuses uploads over.
#
# Worth having as a script rather than a memory: each of these fails late, after an
# archive and an upload, with an error code rather than a sentence.
set -uo pipefail

APP="${1:-}"
if [ -z "$APP" ] || [ ! -d "$APP" ]; then
  echo "usage: $0 /path/to/MurmurPhone.app" >&2
  exit 2
fi
PLIST="$APP/Info.plist"
FAILED=0

need() {
  local key="$1"
  local value
  value=$(/usr/libexec/PlistBuddy -c "Print :$key" "$PLIST" 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g')
  if [ -z "$value" ]; then
    echo "MISSING  $key"
    FAILED=1
  else
    echo "ok       $key = $value"
  fi
}

need CFBundleIdentifier
need CFBundleVersion
need CFBundleShortVersionString
# Nested, not top level. Apple looks for it here, and a top-level check reports a false
# absence, which is exactly the wrong way round for a preflight.
need "CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName"
need LSRequiresIPhoneOS
need ITSAppUsesNonExemptEncryption
need MinimumOSVersion
need NSMicrophoneUsageDescription

# An app icon carrying an alpha channel is refused outright.
ICON="$(dirname "$0")/../App-iOS/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
if [ -f "$ICON" ]; then
  if python3 -c "
import sys
from PIL import Image
im = Image.open('$ICON')
sys.exit(1 if 'A' in im.getbands() or im.size != (1024, 1024) else 0)
" 2>/dev/null; then
    echo "ok       app icon is 1024x1024 with no alpha"
  else
    echo "PROBLEM  app icon must be 1024x1024 and carry no alpha channel"
    FAILED=1
  fi
fi

echo
if [ "$FAILED" -eq 0 ]; then
  echo "Preflight passed."
else
  echo "Preflight found problems above. Fix them before uploading." >&2
fi
exit "$FAILED"
