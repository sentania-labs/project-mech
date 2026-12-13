#!/usr/bin/env bash
# Two real game processes on localhost: a headless host and a headless joiner.
#   1. the joiner orders one of its units to move; the host applies it and the
#      joiner's received state shows it
#   2. kill the joiner: the host pauses the battle
#   3. start the joiner again: it finds its saved token for that host and
#      proves it holds it; the battle resumes
#   3b. freeze the joiner (SIGSTOP) until the host drops it, thaw it: it
#      reconnects by itself and the battle resumes
#   4. kill it again: with a short timeout, side two concedes
# Kills every process it started, also on failure. Exit 0 = pass.
# The token itself never appears in arguments, status files or this output.
# Env: LAN_TEST_PORT (default 24870), LAN_TEST_KEEP=1 keeps the work folder.
# `tools/lan_test.sh --self-test` checks only the process bookkeeping.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

PORT=${LAN_TEST_PORT:-24870}
DROP_TIMEOUT=10
UNIT=4             # side two's first unit
GOAL_X=-100
GOAL_Z=-200
work=$(mktemp -d "${TMPDIR:-/tmp}/lan_test.XXXXXX")
# Children still running. A child is taken off once it has been reaped, so
# cleanup never signals a number the system may have given to someone else.
pids=()

# stop_pid PID: kill a child, reap it, forget it.
stop_pid() {
  local p=$1 keep=() q
  kill -CONT "$p" 2>/dev/null
  kill -9 "$p" 2>/dev/null
  wait "$p" 2>/dev/null
  for q in "${pids[@]}"; do
    [ "$q" = "$p" ] || keep+=("$q")
  done
  pids=("${keep[@]}")
}

cleanup() {
  local p
  for p in "${pids[@]}"; do
    stop_pid "$p"
  done
  if [ "${LAN_TEST_KEEP:-0}" = 1 ]; then
    echo "work folder kept: $work"
  else
    rm -rf "$work"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

fail() {
  echo "FAIL: $*"
  for f in "$work"/*.log; do
    echo "--- $f (last 25 lines)"
    tail -25 "$f"
  done
  for f in "$work"/*.json; do
    echo "--- $f"
    cat "$f"; echo
  done
  exit 1
}

# q FILE EXPR: print a Python expression over the status JSON `s`.
# t FILE EXPR: succeed if it is true.
q() { _status print "$@"; }
t() { _status test "$@"; }
_status() {
  python3 -I -c '
import json, sys
try:
    s = json.load(open(sys.argv[2]))
except Exception:
    sys.exit(2)
try:
    v = eval(sys.argv[3], {"__builtins__": {"abs": abs, "len": len}}, {"s": s})
except Exception:
    sys.exit(3)
if sys.argv[1] == "test":
    sys.exit(0 if v is True else 1)
print(v)
' "$1" "$2" "$3"
}

# wait_for SECONDS FILE EXPR WHAT
wait_for() {
  local deadline=$((SECONDS + $1))
  while [ $SECONDS -lt "$deadline" ]; do
    if t "$2" "$3" 2>/dev/null; then
      echo "ok: $4"
      return 0
    fi
    sleep 0.25
  done
  fail "timed out after $1 s waiting for: $4"
}

run_game() {  # LOG ARGS...
  local log=$1; shift
  godot --headless --path . --max-fps 30 res://scenes/lan_lobby.tscn -- "$@" >"$log" 2>&1 &
  pids+=($!)
}

if [ "${1:-}" = "--self-test" ]; then
  sleep 60 & pids+=($!); a=$!
  sleep 60 & pids+=($!); b=$!
  stop_pid "$a"
  if [ "${pids[*]}" != "$b" ] || kill -0 "$a" 2>/dev/null; then
    echo "FAIL: self-test: after stopping $a the list is '${pids[*]}'"; exit 1
  fi
  stop_pid "$b"
  [ ${#pids[@]} -eq 0 ] || { echo "FAIL: self-test: list not empty"; exit 1; }
  echo "PASS: self-test"
  exit 0
fi

tools/import.sh || exit 1
export LIBGL_ALWAYS_SOFTWARE=1

H="$work/host.json"
J="$work/join.json"
run_game "$work/host.log" --lan-host --lan-autostart --lan-port="$PORT" \
  --lan-drop-timeout="$DROP_TIMEOUT" --lan-status="$H"
host_pid=${pids[-1]}
wait_for 30 "$H" 's["session"] == "lobby"' "host listening"

run_game "$work/join1.log" --lan-join=127.0.0.1 --lan-port="$PORT" --lan-status="$J" \
  --lan-config="$work/join.cfg" --lan-test-move="$UNIT:$GOAL_X:$GOAL_Z"
join_pid=${pids[-1]}
wait_for 40 "$H" 's["session"] == "running" and s["joiner"]' "battle running with the joiner"
wait_for 40 "$J" 's.get("have_state") and s["link"] == "connected"' "joiner has state from the host"

# 1. The order.
wait_for 10 "$H" "s['units'][$UNIT]['order'] == 1 and abs(s['units'][$UNIT]['order_x'] - $GOAL_X) < 0.01 and abs(s['units'][$UNIT]['order_z'] - $GOAL_Z) < 0.01" \
  "host applied the joiner's move order"
start_z=$(q "$J" "s['units'][$UNIT]['z']")
wait_for 10 "$J" "s['units'][$UNIT]['order'] == 1 and abs(s['units'][$UNIT]['order_x'] - $GOAL_X) < 0.01" \
  "joiner's received state shows the order"
wait_for 10 "$J" "abs(s['units'][$UNIT]['z'] - ($start_z)) > 2.0" "joiner sees its unit moving"
t "$H" "s['units'][0]['order'] == 0" || fail "a side one unit took an order it should not have"
t "$J" 's["has_token"]' || fail "no session token issued"
grep -q '^token="[0-9a-f]\{32\}"$' "$work/join.cfg" || fail "token not saved for the rejoin"
echo "ok: token issued and saved"

# 2. Drop.
stop_pid "$join_pid"
wait_for 15 "$H" 's["session"] == "dropped"' "host paused for the dropped joiner"
t1=$(q "$H" 's["time"]')
sleep 2
t "$H" "abs(s['time'] - $t1) < 1e-6" || fail "battle kept running while the joiner was away"
echo "ok: battle clock stopped while paused"

# 3. Rejoin: same address and port, so the saved token is used.
run_game "$work/join2.log" --lan-join=127.0.0.1 --lan-port="$PORT" --lan-status="$J.2" \
  --lan-config="$work/join.cfg"
join_pid=${pids[-1]}
wait_for 30 "$J.2" 's.get("have_state") and s["link"] == "connected"' "rejoined joiner has the full state"
t "$J.2" "abs(s['units'][$UNIT]['order_x'] - $GOAL_X) < 0.01" || fail "rejoined joiner's state lacks the earlier order"
wait_for 10 "$H" "s['session'] == 'running' and s['time'] > $t1 + 0.5" "battle resumed after the countdown"
t "$J.2" 's["rejected"] == 0' || fail "joiner dropped packets as invalid"

# 3b. A network blip: freeze the joiner until the host gives up on it, then
# thaw it. It must notice and reconnect by itself with its token.
kill -STOP "$join_pid"
wait_for 15 "$H" 's["session"] == "dropped"' "host paused for the frozen joiner"
kill -CONT "$join_pid"
wait_for 30 "$H" 's["session"] == "running" and s["joiner"]' "thawed joiner reconnected and the battle resumed"
t "$J.2" 's["link"] == "connected"' || fail "joiner link not connected after the blip"

# 4. Drop again and let the time run out.
stop_pid "$join_pid"
wait_for 15 "$H" 's["session"] == "dropped"' "host paused again"
wait_for $((DROP_TIMEOUT + 10)) "$H" 's["result"].get("winner") == 1 and s["result"].get("reason") == "side two disconnected"' \
  "side two conceded after the timeout"
t "$H" 's["session"] == "over"' || fail "session not over"

kill -0 "$host_pid" 2>/dev/null || fail "host process died"
saved=$(sed -n 's/^token="\(.*\)"$/\1/p' "$work/join.cfg")
if [ -n "$saved" ] && grep -qF "$saved" "$work"/*.json "$work"/*.log; then
  echo "FAIL: the token shows in a status file or log (not printed)"
  exit 1
fi
if grep -E "SCRIPT ERROR|Parse Error" "$work"/*.log >/dev/null; then
  fail "script errors in a log"
fi
echo "PASS: lan_test"
