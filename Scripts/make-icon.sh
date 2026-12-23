#!/bin/bash
# Builds Resources/AppIcon.icns from two drawings: AppIcon.png, and the simpler
# AppIcon-small.png for 16 and 32 pt, where fine splashes would blur. Both PNGs are
# exports of the SVG with the same name.

set -euo pipefail
cd "$(dirname "$0")/.."

ICONSET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ICONSET"

for pt in 16 32 128 256 512; do
  src=Resources/AppIcon.png
  [ "$pt" -le 32 ] && src=Resources/AppIcon-small.png
  sips -z "$pt" "$pt" "$src" --out "$ICONSET/icon_${pt}x${pt}.png" >/dev/null
  sips -z $((pt * 2)) $((pt * 2)) "$src" --out "$ICONSET/icon_${pt}x${pt}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
echo "Wrote Resources/AppIcon.icns"
rm -rf "$ICONSET"
