#!/usr/bin/env bash
# Usage: tools/fight.sh [seed]
# Fights the eight real units (side one _01 vs side two _02, 600 m apart, flat
# ground, auto orders) and prints the log and a summary.
set -uo pipefail
cd "$(dirname "$0")/.."
tools/import.sh || exit 1
out=$(godot --headless --path . --script res://tools/fight.gd -- "${1:-1}" 2>&1)
rc=$?
printf '%s\n' "$out"
if echo "$out" | grep -qE "SCRIPT ERROR|Parse Error|^ERROR:"; then rc=1; fi
exit $rc
