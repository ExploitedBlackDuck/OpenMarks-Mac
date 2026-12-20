#!/bin/sh
# Build the ten macOS representations from the same transparent master.
set -eu
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
icons="$stage/OpenMarks.iconset"
mkdir "$icons"
for pt in 16 32 128 256 512; do
  for scale in 1 2; do
    px=$((pt * scale))
    suffix=''
    if [ "$scale" -eq 2 ]; then suffix='@2x'; fi
    sips -z "$px" "$px" assets/OpenMarks.png --out "$icons/icon_${pt}x${pt}${suffix}.png" >/dev/null
  done
done
cp "$icons/icon_128x128.png" "$2"
rustc --edition 2024 mac/pack_icon.rs -o "$stage/pack_icon"
"$stage/pack_icon" "$icons" "$1"
