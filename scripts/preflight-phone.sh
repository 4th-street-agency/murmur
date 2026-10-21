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
need LSRequiresIPhoneOS
need ITSAppUsesNonExemptEncryption
need MinimumOSVersion
need NSMicrophoneUsageDescription

# Nested, not top level. Apple looks for the icon name here. The icon itself is
# compiled from the Icon Composer bundle, so a missing Assets.car means actool
# never emitted one.
if [ -f "$APP/Assets.car" ]; then
  echo "ok       Assets.car"
else
  echo "MISSING  Assets.car"
  FAILED=1
fi
ICON_NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName" "$PLIST" 2>/dev/null || true)
if [ "$ICON_NAME" = "murmur" ]; then
  echo "ok       CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName = murmur"
else
  echo "PROBLEM  CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName must be murmur"
  FAILED=1
fi

echo
if [ "$FAILED" -eq 0 ]; then
  echo "Preflight passed."
else
  echo "Preflight found problems above. Fix them before uploading." >&2
fi
exit "$FAILED"
