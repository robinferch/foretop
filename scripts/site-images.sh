#!/bin/zsh
# Makes the website's pictures from the App Store pictures. Needs ImageMagick.
set -euo pipefail
cd "$(dirname "$0")/.."
screens=Marketing/AppStore/assets/screens out=docs/assets
for lang rows in en "886 1108" de "790 1012"; do
  dots=""
  # Simulator pictures leave secret fields empty; a device shows dots.
  for y in ${=rows}; do for i in {0..15}; do x=$((131 + i * 25)); dots+="circle $x,$y $((x + 9)),$y "; done; done
  for name in recording review zones; do magick $screens/$lang/iphone-$name.jpg -resize 660x -quality 82 $out/$lang-$name.webp; done
  magick $screens/$lang/iphone-proxy.jpg -fill black -draw "$dots" -resize 660x -quality 82 $out/$lang-proxy.webp
  magick $screens/$lang/ipad-live.jpg -resize 1600x -quality 82 $out/$lang-ipad.webp
done
# The whole scene, with a little more wall above it.
magick Marketing/AppStore/export/en-US/header.png -crop 3440x1646+400+0 +repage -background '#0b7a5c' -gravity south -extent 3440x1806 -resize 1200x630! -quality 88 $out/share.jpg
magick -background none assets/icon.svg -resize 180x180 $out/icon.png
