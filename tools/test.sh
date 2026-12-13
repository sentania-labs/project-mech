#!/usr/bin/env bash
# Run every test headless. Exits nonzero on any failure. Optional arg: path filter.
set -uo pipefail
cd "$(dirname "$0")/.."
export LIBGL_ALWAYS_SOFTWARE=1
# Import once so class_name and resources resolve on a fresh checkout.
godot --headless --path . --import >/dev/null 2>&1 || true
out=$(godot --headless --path . --script res://tests/runner.gd -- "$@" 2>&1)
rc=$?
echo "$out"
# Script parse errors can still exit 0; treat them as failure.
if echo "$out" | grep -qE "SCRIPT ERROR|Parse Error"; then rc=1; fi
exit $rc
