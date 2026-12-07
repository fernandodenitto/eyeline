#!/bin/bash
# Builds a universal Eyeline.app and packs it into dist/Eyeline-<version>.dmg, with the
# usual Applications shortcut next to it. Needs only the Command Line Tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${EYELINE_VERSION:-1.2.0}"
DIST="$ROOT/dist"
STAGE="$(mktemp -d)"
DMG="$DIST/Eyeline-$VERSION.dmg"
trap 'rm -rf "$STAGE"' EXIT

EYELINE_VERSION="$VERSION" EYELINE_UNIVERSAL=1 EYELINE_APP="$STAGE/Eyeline.app" \
    "$ROOT/Scripts/build-app.sh"

echo "▸ Packing $DMG"
ln -s /Applications "$STAGE/Applications"
mkdir -p "$DIST"
rm -f "$DMG"
hdiutil create -volname "Eyeline $VERSION" -srcfolder "$STAGE" -fs HFS+ \
    -format UDZO -imagekey zlib-level=9 -quiet "$DMG"
codesign --force --sign - --timestamp=none "$DMG"
hdiutil verify -quiet "$DMG"

echo "✓ $DMG"
echo "  $(du -h "$DMG" | cut -f1)  sha256 $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
