#!/bin/bash
# Builds the Mac app and puts it in /Applications.
#
# This existed only in someone's head, which is how a build sat in DerivedData all
# afternoon while the app being restarted to look at it was the morning's. Running this is
# the only thing that changes what launches from the Dock.
#
#   ./scripts/install-mac.sh              build Release and install
#   ./scripts/install-mac.sh --debug      build Debug instead
#   ./scripts/install-mac.sh --restart    quit Murmur first and reopen it afterwards
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIGURATION=Release
RESTART=no
for argument in "$@"; do
    case "$argument" in
        --debug) CONFIGURATION=Debug ;;
        --restart) RESTART=yes ;;
        *) echo "Unknown option: $argument" >&2; exit 2 ;;
    esac
done

# Pinned, because a beta Xcode refuses to sign for this team and the failure it gives says
# nothing about which Xcode it used.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

DESTINATION=/Applications/Murmur.app

if ! command -v xcodegen >/dev/null; then
    echo "xcodegen is not installed. brew install xcodegen" >&2
    exit 1
fi
xcodegen generate >/dev/null

echo "Building Murmur ($CONFIGURATION)…"
DERIVED=$(mktemp -d)
trap 'rm -rf "$DERIVED"' EXIT
xcodebuild \
    -project Murmur.xcodeproj \
    -scheme Murmur \
    -configuration "$CONFIGURATION" \
    -derivedDataPath "$DERIVED" \
    build >"$DERIVED/build.log" 2>&1 || {
        echo "Build failed. The last of it:" >&2
        grep -E "error:" "$DERIVED/build.log" | head -20 >&2
        exit 1
    }

BUILT="$DERIVED/Build/Products/$CONFIGURATION/Murmur.app"
[ -d "$BUILT" ] || { echo "No app at $BUILT" >&2; exit 1; }

# The MCP server rides inside the bundle, so connecting an agent needs no build step and
# the server can never be a different vintage from the app it reads for.
echo "Building the agent server…"
swift build -c release --product murmur-mcp >"$DERIVED/mcp.log" 2>&1 || {
    echo "Could not build murmur-mcp. The last of it:" >&2
    tail -20 "$DERIVED/mcp.log" >&2
    exit 1
}
cp "$(swift build -c release --show-bin-path)/murmur-mcp" "$BUILT/Contents/MacOS/murmur-mcp"

WAS_RUNNING=no
if pgrep -f "$DESTINATION/Contents/MacOS/Murmur" >/dev/null; then
    WAS_RUNNING=yes
fi

if [ "$RESTART" = yes ] && [ "$WAS_RUNNING" = yes ]; then
    echo "Quitting Murmur…"
    osascript -e 'tell application "Murmur" to quit' || true
    for _ in $(seq 1 20); do
        pgrep -f "$DESTINATION/Contents/MacOS/Murmur" >/dev/null || break
        sleep 0.5
    done
fi

echo "Installing to $DESTINATION…"
# ditto rather than cp: it carries the bundle's extended attributes and its signature.
rm -rf "$DESTINATION"
ditto "$BUILT" "$DESTINATION"

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$DESTINATION/Contents/Info.plist" 2>/dev/null || echo "?")
echo "Installed Murmur $VERSION ($CONFIGURATION)."

if [ "$RESTART" = yes ]; then
    open "$DESTINATION"
    echo "Reopened."
elif [ "$WAS_RUNNING" = yes ]; then
    echo
    echo "Murmur is still running the old build. Quit it and open it again to see this one."
fi
