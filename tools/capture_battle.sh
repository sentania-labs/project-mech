#!/usr/bin/env bash
# Usage: tools/capture_battle.sh <seconds> <out.mp4> [seed]
# Records scenes/battle.tscn with both sides on auto orders and the camera
# following the action. No display needed (xvfb, software GL); see capture_video.sh.
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: $0 <seconds> <out.mp4> [seed]"; exit 64; }
cd "$(dirname "$0")/.."
export BATTLE_AUTO=1
[ $# -ge 3 ] && export BATTLE_SEED=$3
exec tools/capture_video.sh scenes/battle.tscn "$2" "$1"
