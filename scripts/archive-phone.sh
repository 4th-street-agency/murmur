#!/bin/bash
# Builds a signed, TestFlight-ready .ipa of the iPhone app, and optionally uploads it.
#
#   ./scripts/archive-phone.sh            build and sign only
#   ./scripts/archive-phone.sh --upload   also send it to App Store Connect
#
# Why it archives unsigned and signs at export, which looks backwards:
#
# `xcodebuild archive` with automatic signing insists on an iOS App *Development*
# provisioning profile, and Apple will not issue one to a team with no registered devices.
# A team that has never had a device plugged in therefore cannot archive, even though the
# build is destined for the App Store, where no device is involved. Overriding
# CODE_SIGN_IDENTITY does not help either: it conflicts with automatic signing and fails.
#
# Exporting is a different path. `-exportArchive` with method app-store-connect asks for a
# distribution certificate and an App Store profile, neither of which is tied to a device,
# and `-allowProvisioningUpdates` creates both on first run. So the archive is made
# unsigned and the export does the signing.
set -euo pipefail

if [ -z "${MURMUR_TEAM_ID:-}" ]; then
  echo "MURMUR_TEAM_ID is not set." >&2
  echo "Find it in Xcode > Settings > Accounts, then: export MURMUR_TEAM_ID=A1B2C3D4E5" >&2
  exit 1
fi

UPLOAD=no
[ "${1:-}" = "--upload" ] && UPLOAD=yes

cd "$(dirname "$0")/.."

# App Store Connect refuses anything built by a beta Xcode: "Unsupported SDK or Xcode
# version". This machine has the beta selected by xcode-select, so the upload failed after
# a full build and a full upload. Pinned here rather than changed globally, because
# xcode-select is the whole machine's setting and belongs to whoever set it.
if [ -d /Applications/Xcode.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
elif [[ "$(xcode-select -p)" == *"Xcode-beta"* ]]; then
  echo "Only a beta Xcode is installed. App Store Connect will refuse the upload." >&2
  echo "Install a release Xcode from developer.apple.com/download/applications." >&2
  exit 1
fi
echo "Using $(xcodebuild -version | head -1) from $(dirname "$(dirname "${DEVELOPER_DIR:-$(xcode-select -p)}")")"

command -v xcodegen >/dev/null && xcodegen generate

OUT="${TMPDIR:-/tmp}/murmur-phone-$(date +%Y%m%d-%H%M%S)"
ARCHIVE="$OUT/MurmurPhone.xcarchive"
mkdir -p "$OUT"

echo "==> Archiving"
xcodebuild -project Murmur.xcodeproj \
  -scheme MurmurPhone \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  archive

echo
echo "==> Preflight"
"$(dirname "$0")/preflight-phone.sh" "$ARCHIVE/Products/Applications/MurmurPhone.app"

if [ "$UPLOAD" = yes ]; then
  DESTINATION=upload
  echo
  echo "==> Signing and uploading to App Store Connect"
else
  DESTINATION=export
  echo
  echo "==> Signing"
fi

cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>teamID</key><string>$MURMUR_TEAM_ID</string>
    <key>signingStyle</key><string>automatic</string>
    <key>uploadSymbols</key><true/>
    <key>destination</key><string>$DESTINATION</string>
</dict>
</plist>
PLIST

xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$OUT/export" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -allowProvisioningUpdates

echo
if [ "$UPLOAD" = yes ]; then
  echo "Uploaded. It appears in App Store Connect > your app > TestFlight after"
  echo "processing, usually within about fifteen minutes."
else
  echo "Signed build: $OUT/export/MurmurPhone.ipa"
  echo "Run again with --upload to send it, once the app record exists."
fi
