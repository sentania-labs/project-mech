Developer scripts: test runner, capture.

- `play.sh [--side=2] [--seed=N] [--auto]`: play the battle in a window.
- `capture_battle.sh <seconds> <out.mp4> [seed]`: record the battle with both sides on auto orders and a follow camera, headless.
- `lan_test.sh`: two real game processes on localhost (headless host and joiner): a joiner order reaches the host, a killed joiner pauses the battle, a rejoin with the token resumes it, a second kill ends in side two conceding. Kills everything it started, also on failure. `LAN_TEST_PORT` (default 24870), `LAN_TEST_KEEP=1` keeps the logs, `--self-test` checks only its process bookkeeping.
