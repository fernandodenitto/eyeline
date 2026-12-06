#!/bin/bash
# Rebuilds every raster of the Eyeline app icon from Design/icon/AppIcon.svg:
#   Design/icon/AppIcon-1024.png   (transparent outside the icon shape)
#   Resources/AppIcon.icns         (16, 32, 128, 256, 512 at 1x and 2x)
# Needs only what ships with macOS (sips, iconutil) plus Google Chrome,
# which rasterises the SVG headlessly. Override the browser with CHROME=...
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SVG="$HERE/AppIcon.svg"
PNG="$HERE/AppIcon-1024.png"
ICNS="$ROOT/Resources/AppIcon.icns"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"

[ -f "$SVG" ] || { echo "missing $SVG" >&2; exit 1; }
[ -x "$CHROME" ] || { echo "Chrome not found at $CHROME (set CHROME=...)" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/eyeline-icon.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# 1. SVG -> 1024 px PNG with real alpha.
cp "$SVG" "$WORK/icon.svg"
cat > "$WORK/icon.html" <<'HTML'
<!doctype html>
<html><head><meta charset="utf-8">
<style>html,body{margin:0;padding:0;background:transparent;overflow:hidden}
img{display:block;width:1024px;height:1024px}</style></head>
<body><img src="icon.svg"></body></html>
HTML

"$CHROME" --headless=new --disable-gpu --no-first-run --hide-scrollbars \
  --user-data-dir="$WORK/profile" \
  --default-background-color=00000000 \
  --force-device-scale-factor=1 --window-size=1024,1024 \
  --screenshot="$WORK/render.png" "file://$WORK/icon.html" >/dev/null 2>&1

[ -s "$WORK/render.png" ] || { echo "Chrome produced no screenshot" >&2; exit 1; }
W="$(sips -g pixelWidth "$WORK/render.png" | awk '/pixelWidth/{print $2}')"
H="$(sips -g pixelHeight "$WORK/render.png" | awk '/pixelHeight/{print $2}')"
[ "$W" = 1024 ] && [ "$H" = 1024 ] || { echo "render is ${W}x${H}, expected 1024x1024" >&2; exit 1; }
cp "$WORK/render.png" "$PNG"

# 2. PNG -> iconset.
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$PNG" --out "$SET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$PNG" --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done

# 3. iconset -> icns.
mkdir -p "$(dirname "$ICNS")"
iconutil --convert icns --output "$ICNS" "$SET"

echo "wrote $PNG"
echo "wrote $ICNS"
