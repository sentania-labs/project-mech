#!/usr/bin/env bash
# Import project resources. Fails if Godot exits nonzero or logs an import/script error.
set -uo pipefail
cd "$(dirname "$0")/.."
out=$(godot --headless --path . --import 2>&1)
rc=$?
if [ $rc -ne 0 ] || echo "$out" | grep -qE "Error importing|ERROR:|SCRIPT ERROR|Parse Error"; then
  echo "$out" >&2
  echo "import failed" >&2
  exit 1
fi
