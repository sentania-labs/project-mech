#!/usr/bin/env bash
set -uo pipefail

project_dir=$(cd "$(dirname "$0")/.." && pwd) || exit 1
out=$(godot --headless --path "$project_dir" --script res://data/check_data.gd -- "$@" 2>&1)
rc=$?
printf '%s\n' "$out"
if [[ "$out" == *"SCRIPT ERROR"* || "$out" == *"Parse Error"* ]]; then rc=1; fi
exit "$rc"
