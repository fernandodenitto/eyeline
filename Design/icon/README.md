# Eyeline app icon

Concept: the camera notch hangs from the top edge of a graphite squircle and the script runs down from it.
The first line, right under the camera, is the amber "eye line" (`#FFB224`); the lines below fade with distance.

`AppIcon.svg` is the master (1024 canvas, 824 superellipse on the macOS icon grid). Rebuild every raster with:

    Design/icon/build-icon.sh

That writes `Design/icon/AppIcon-1024.png` and `Resources/AppIcon.icns`. It needs Google Chrome (headless SVG render), `sips` and `iconutil`.
