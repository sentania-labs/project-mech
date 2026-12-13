#!/usr/bin/env bash
# Usage: tools/capture.sh <scene> <out.png> [frames]
# Needs: godot, xvfb-run (package xvfb), Mesa software GL (libgl1-mesa-dri).
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: $0 <scene> <out.png> [frames]"; exit 64; }
cd "$(dirname "$0")/.."
scene=$1; out=$(realpath -m "$2"); frames=${3:-10}
mkdir -p "$(dirname "$out")"
export LIBGL_ALWAYS_SOFTWARE=1
godot --headless --path . --import >/dev/null 2>&1 || true
# gl_compatibility works on software GL; Forward+ needs Vulkan.
xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --audio-driver Dummy \
  --rendering-method gl_compatibility --resolution 1280x720 \
  --script res://tools/capture.gd -- "$scene" "$out" "$frames"
[ -s "$out" ] || { echo "no image produced" >&2; exit 1; }
