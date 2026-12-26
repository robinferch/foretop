#!/bin/zsh
# Renders the App Store pictures to export/en-US and export/de-DE with headless Chrome.
# iPhone 6.9": 1320 × 2868, iPad 13" landscape: 2752 × 2064.
set -euo pipefail
cd "$(dirname "$0")"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
ids=(${(f)"$(grep -oE 'id: "[a-z0-9-]+"' slides.js | sed -E 's/.*"(.*)"/\1/')"})
work=$(mktemp -d)
for lang locale in en en-US de de-DE; do
  mkdir -p export/$locale
  for id in $ids; do
    [[ $id == ipad-* ]] && size=2752,2064 || size=1320,2868
    "$CHROME" --headless=new --user-data-dir=$work/$lang-$id --hide-scrollbars --force-device-scale-factor=1 --force-color-profile=srgb \
      --allow-file-access-from-files --virtual-time-budget=4000 --window-size=$size --screenshot=$work/$lang-$id.png \
      "file://$PWD/index.html?lang=$lang&slide=$id" >/dev/null 2>&1
    # App Store Connect rejects pictures with transparency.
    ffmpeg -nostdin -v error -y -i $work/$lang-$id.png -pix_fmt rgb24 export/$locale/$id.png
  done
done
ls export/*
