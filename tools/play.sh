#!/usr/bin/env bash
# Usage: tools/play.sh [--side=2] [--seed=N] [--auto]
# Plays scenes/battle.tscn in a window (needs a display). You command side one
# unless --side=2; --auto puts both sides on auto orders with a follow camera.
set -euo pipefail
cd "$(dirname "$0")/.."
tools/import.sh || exit 1
exec godot --path . scenes/battle.tscn -- "$@"
