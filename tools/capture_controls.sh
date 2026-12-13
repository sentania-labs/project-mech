#!/usr/bin/env bash
# Controls-brief evidence: five stills of the battle scene driven through the
# player paths (zoom, pause). Usage: tools/capture_controls.sh <out-dir>
# Needs: godot, xvfb-run (package xvfb), Mesa software GL.
set -euo pipefail
[ $# -ge 1 ] || { echo "usage: $0 <out-dir>"; exit 64; }
cd "$(dirname "$0")/.."
out=$(realpath -m "$1")
mkdir -p "$out"
export LIBGL_ALWAYS_SOFTWARE=1
tools/import.sh || exit 1
# gl_compatibility works on software GL; Forward+ needs Vulkan.
xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --audio-driver Dummy \
  --rendering-method gl_compatibility --resolution 1280x720 \
  --script res://tools/capture_controls.gd -- "$out"
[ -s "$out/default.png" ] || { echo "no images produced" >&2; exit 1; }