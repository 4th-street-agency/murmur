#!/bin/bash
# Archives the iPhone app for TestFlight and opens it in Xcode's Organizer.
#
# The upload itself is left to the Organizer on purpose: it needs your App Store Connect
# credentials, and this script has no business handling them.
#
# -allowProvisioningUpdates lets Xcode create the signing certificate and the provisioning
# profile on first run. Signing in to Xcode does not create either of them, so without
# this the first archive fails on a machine that has only ever had an Apple ID added.
set -euo pipefail

if [ -z "${MURMUR_TEAM_ID:-}" ]; then
  echo "MURMUR_TEAM_ID is not set." >&2
  echo "Find it in Xcode > Settings > Accounts, then: export MURMUR_TEAM_ID=A1B2C3D4E5" >&2
  exit 1
fi

cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null && xcodegen generate

ARCHIVE="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)/Murmur-phone-$(date +%H%M%S).xcarchive"
mkdir -p "$(dirname "$ARCHIVE")"

xcodebuild -project Murmur.xcodeproj \
  -scheme MurmurPhone \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$MURMUR_TEAM_ID" \
  archive

echo
"$(dirname "$0")/preflight-phone.sh" "$ARCHIVE/Products/Applications/MurmurPhone.app"

echo
echo "Archived to $ARCHIVE"
echo "Opening the Organizer. Distribute App > TestFlight Internal Only > Upload."
open -a Xcode "$ARCHIVE"
