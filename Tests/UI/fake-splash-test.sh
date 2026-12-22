#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
FAKE="$HERE/fake/splash"
FIXTURE="$HERE/../Fixtures/serve_help_1_9_1.txt"
TMP=$(mktemp -d)
PID=""
cleanup() {
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
    kill -TERM "$PID"
    wait "$PID" 2>/dev/null || true
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

[ "$("$FAKE" --version)" = "Splash 1.9.1" ]
"$FAKE" serve --help | cmp - "$FIXTURE"
PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')
while [ "$PORT" = 8000 ] || [ "$PORT" = 9000 ]; do
  PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')
done
start() {
  local model=$1
  FAKE_SPLASH_START_DELAY=1 "$FAKE" serve --model "$model" --port "$PORT" >"$TMP/server.log" 2>&1 &
  PID=$!
  for _ in {1..50}; do
    curl -fsS "http://127.0.0.1:$PORT/status" >"$TMP/status.json" 2>/dev/null && return
    sleep 0.05
  done
  echo "fake server failed to start" >&2
  return 1
}
stop() {
  kill -TERM "$PID"
  wait "$PID"
  PID=""
  for _ in {1..50}; do
    if ! curl -fsS --max-time 0.1 "http://127.0.0.1:$PORT/status" >/dev/null 2>&1; then return; fi
    sleep 0.05
  done
  echo "port still open after SIGTERM" >&2
  return 1
}
assert_status() {
  python3 - "$TMP/status.json" "$1" "$2" <<'PY'
import json,sys
j=json.load(open(sys.argv[1]))
assert j["ready"] is (sys.argv[2] == "true"), j["ready"]
assert j["instance"]["model"] == sys.argv[3], j["instance"]["model"]
PY
}
start "first/model"
assert_status false "first/model"
# The app finds its server by a command-line token named splash.
[[ "$(ps -p "$PID" -o args=)" == *"/splash serve "* ]]
sleep 1.05
curl -fsS "http://127.0.0.1:$PORT/status" >"$TMP/status.json"
assert_status true "first/model"
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/not-status")" = 404 ]
stop
start "second/model"
sleep 1.05
curl -fsS "http://127.0.0.1:$PORT/status" >"$TMP/status.json"
assert_status true "second/model"
stop
echo "PASS: fake splash CLI, status, restart and shutdown"
