#!/bin/bash
# Renders the admin panel's preview of every recipe: one seamless idle loop of the model over the
# gift backdrop, as <out>/redo-<N>.preview.mp4 (H.264, 400px, ~100-200 KB).
#   cards.sh <recipes dir> <out dir>
set -euo pipefail
RECIPES="$(cd "$1" && pwd)"
mkdir -p "$2"
OUT="$(cd "$2" && pwd)"
FRAMES="$(mktemp -d)"
trap 'rm -rf "$FRAMES"' EXIT
"$(dirname "$0")/render.sh" video "$FRAMES" "$RECIPES" 400 3 card
for dir in "$FRAMES"/redo-*; do
  name="$(basename "$dir")"
  ffmpeg -v error -y -loop 1 -i "$FRAMES/backdrop.png" -framerate 25 -i "$dir/%04d.png" \
    -filter_complex "[0][1]overlay=shortest=1,format=yuv420p" \
    -c:v libx264 -crf 26 -preset slow -movflags +faststart -an "$OUT/$name.preview.mp4"
done
