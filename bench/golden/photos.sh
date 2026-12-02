#!/bin/bash
# Copies macOS stock photos into the golden folder as JPEGs with camera-style names.
cd "$(dirname "$0")/../.."
D=Fixtures/golden-folder; P="/Library/User Pictures"
while IFS='|' read -r src dst; do
  sips -s format jpeg -Z 1200 "$P/$src" --out "$D/$dst" >/dev/null 2>&1 && echo "ok $dst" || echo "FAIL $src"
done <<'L'
Animals/Eagle.heic|IMG_0101.jpg
Animals/Owl.heic|IMG_0102.jpg
Animals/Parrot.heic|IMG_0103.jpg
Animals/Penguin.heic|IMG_0104.jpg
Flowers/Lotus.heic|IMG_0201.jpg
Flowers/Sunflower.heic|IMG_0202.jpg
Flowers/Red Rose.heic|IMG_0203.jpg
Flowers/Dahlia.heic|IMG_0204.jpg
Sports/Basketball.heic|IMG_0301.jpg
Sports/Football.heic|IMG_0302.jpg
Sports/Tennis.heic|IMG_0303.jpg
L
ls "$D" | wc -l
