#!/usr/bin/env bash
# Usage: tools/capture_video.sh <scene> <out.mp4> <seconds>
# Needs: godot, xvfb-run, ffmpeg, Mesa software GL. Fixed 30 fps movie render.
set -euo pipefail
[ $# -ge 3 ] || { echo "usage: $0 <scene> <out.mp4> <seconds>"; exit 64; }
cd "$(dirname "$0")/.."
scene=$1; out=$(realpath -m "$2"); secs=$3
mkdir -p "$(dirname "$out")"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export LIBGL_ALWAYS_SOFTWARE=1
godot --headless --path . --import >/dev/null 2>&1 || true
xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --audio-driver Dummy \
  --rendering-method gl_compatibility --resolution 1280x720 \
  --write-movie "$tmp/m.avi" --fixed-fps 30 --quit-after $((secs * 30)) "$scene"
ffmpeg -y -loglevel error -i "$tmp/m.avi" -c:v libx264 -pix_fmt yuv420p "$out"
[ -s "$out" ] || { echo "no video produced" >&2; exit 1; }
