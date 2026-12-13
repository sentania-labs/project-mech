#!/usr/bin/env bash
# Controls-brief evidence: five stills of the battle scene driven through
# the player paths (zoom, pause) at one viewport size.
# Usage: tools/capture_controls.sh <out-dir> [1280x720|1920x1080]
# Needs: godot, xvfb-run (package xvfb), Mesa software GL.
set -euo pipefail
[ $# -ge 1 ] || { echo "usage: $0 <out-dir> [size]"; exit 64; }
cd "$(dirname "$0")/.."
out=$(realpath -m "$1")
size=${2:-1280x720}
mkdir -p "$out/$size"
out="$out/$size"
export LIBGL_ALWAYS_SOFTWARE=1
tools/import.sh || exit 1
# gl_compatibility works on software GL; Forward+ needs Vulkan.
w=${size%x*}; h=${size#*x}
xvfb-run -a -s "-screen 0 ${w}x${h}x24" godot --path . --audio-driver Dummy \
  --rendering-method gl_compatibility --resolution "${w}x${h}" \
  --script res://tools/capture_controls.gd -- "$out" "$size"
[ -s "$out/default.png" ] || { echo "no images produced" >&2; exit 1; }