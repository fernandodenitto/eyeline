#!/bin/bash
# Builds build/Eyeline.app from the Swift package. Needs only the Command Line Tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${EYELINE_VERSION:-1.1.0}"
BUILD_NUMBER="${EYELINE_BUILD:-1}"
APP="$ROOT/build/Eyeline.app"

echo "▸ Compiling (release)"
swift build -c release --product Eyeline
swift build -c release --product eyeline-mcp
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "▸ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Eyeline" "$APP/Contents/MacOS/Eyeline"
# The MCP server agents start; it bridges stdio to the running app's local socket.
cp "$BIN_DIR/eyeline-mcp" "$APP/Contents/MacOS/eyeline-mcp"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" \
    "$ROOT/Support/Info.plist" > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# The icon is optional: the app builds and runs without it.
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
    echo "  icon: Resources/AppIcon.icns"
else
    echo "  icon: none (Resources/AppIcon.icns not found)"
fi

plutil -lint "$APP/Contents/Info.plist" > /dev/null

echo "▸ Signing (ad hoc)"
codesign --force --sign - --timestamp=none --identifier app.eyeline.Eyeline.mcp "$APP/Contents/MacOS/eyeline-mcp"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"

echo "✓ $APP"
echo "  Run it:  open \"$APP\""
