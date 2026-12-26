#!/usr/bin/env bash
# =============================================================================
# Batch 5 — Windshield HUD showcase capture pipeline (decoupled from Batch 4
# installer builds; safe to re-run at any time).
#
# Produces:
#   docs/showcase.mp4  — 36 s, H.264 yuv420p, 1280 wide, < 10 MB target
#   docs/showcase.gif  — GitHub-ready, STRICTLY < 10,485,760 bytes
#
# Steps:
#   1. Headless frame capture via the widget-test harness (no device/emulator):
#      SHOWCASE_CAPTURE=1 flutter test test/showcase_capture_test.dart
#      -> docs/frames/frame_0000.png .. frame_0359.png @ 10 fps
#   2. FFmpeg frames -> docs/showcase.mp4 (H.264, yuv420p, faststart)
#   3. Two-pass palette GIF (palettegen max_colors=128:stats_mode=diff,
#      paletteuse dither=bayer:bayer_scale=3)
#   4. Size guard: while GIF >= 10,485,760 bytes, retry stepping
#      resolution 720 -> 640 -> 540, fps 10 -> 8, colors 128 -> 64,
#      then delete palette.png.
#
# Requirements: flutter, ffmpeg on PATH.
# =============================================================================
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

GIF_LIMIT=10485760   # 10 MiB — GitHub hard limit
CAPTURE_FPS=10

command -v ffmpeg >/dev/null || { echo "ERROR: ffmpeg not found on PATH"; exit 1; }
command -v flutter >/dev/null || { echo "ERROR: flutter not found on PATH"; exit 1; }

echo '==> [1/4] headless frame capture (docs/frames)'
rm -rf docs/frames && mkdir -p docs/frames
SHOWCASE_CAPTURE=1 flutter test test/showcase_capture_test.dart
test -f docs/frames/frame_0359.png || { echo "ERROR: capture incomplete"; exit 1; }

echo '==> [2/4] docs/showcase.mp4 (H.264 yuv420p)'
ffmpeg -y -framerate "$CAPTURE_FPS" -i docs/frames/frame_%04d.png \
  -vf "scale=1280:-2:flags=lanczos,format=yuv420p" \
  -c:v libx264 -crf 28 -preset veryslow -movflags +faststart \
  -t 36 docs/showcase.mp4
MP4_SIZE=$(stat -c%s docs/showcase.mp4 2>/dev/null || stat -f%z docs/showcase.mp4)
echo "    showcase.mp4: ${MP4_SIZE} bytes"

echo '==> [3/4] two-pass palette GIF'
# Candidate ladder per spec: width / fps / palette colors.
WIDTHS=(720 640 540)
FPS_LIST=(10 10 8)
COLORS=(128 128 64)

for i in "${!WIDTHS[@]}"; do
  W="${WIDTHS[$i]}"; F="${FPS_LIST[$i]}"; C="${COLORS[$i]}"
  echo "    attempt $((i+1)): width=${W} fps=${F} colors=${C}"
  ffmpeg -y -i docs/showcase.mp4 \
    -vf "fps=${F},scale=${W}:-1:flags=lanczos,palettegen=max_colors=${C}:stats_mode=diff" \
    -frames:v 1 palette.png
  ffmpeg -y -i docs/showcase.mp4 -i palette.png \
    -lavfi "fps=${F},scale=${W}:-1:flags=lanczos [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=3" \
    -loop 0 docs/showcase.gif
  SIZE=$(stat -c%s docs/showcase.gif 2>/dev/null || stat -f%z docs/showcase.gif)
  echo "    showcase.gif: ${SIZE} bytes (limit ${GIF_LIMIT})"
  if [ "$SIZE" -lt "$GIF_LIMIT" ]; then
    echo "    GIF within limit — done."
    break
  fi
  if [ "$i" -eq $((${#WIDTHS[@]} - 1)) ]; then
    echo "ERROR: GIF still >= ${GIF_LIMIT} bytes after full ladder"
    rm -f palette.png
    exit 1
  fi
done

echo '==> [4/4] cleanup'
rm -f palette.png
rm -rf docs/frames
ls -lh docs/showcase.mp4 docs/showcase.gif
echo 'Showcase media generated (root-level media ignored by git; see .gitignore / LFS notes in README).'
