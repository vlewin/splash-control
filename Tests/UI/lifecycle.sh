#!/usr/bin/env bash
# lifecycle.sh — stop, start, crash with automatic recovery (and its limit),
# failed start, quit and take-over, clicked in the real app against
# fake/splash. It kills servers and quits the app, so it runs only inside a
# VM: `make ui-vm-test`.
# shellcheck disable=SC2329 # the conditions below are called through `must`
set -uo pipefail

[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "FAIL: only for a VM"; exit 2; }

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=helpers.sh
# shellcheck disable=SC1091 # helpers.sh is resolved relative to this script at runtime
. "$HERE/helpers.sh"
BUNDLE="$HERE/../../dist/Splash.app"
START_MODE="$HOME/.fake-splash-start"   # fake/splash refuses to start on "fail"
SLOW_STOP="$HOME/.fake-splash-slow-stop"  # fake/splash answers 4 s after SIGTERM

app_pid() { pgrep -f "$APP_PAT" | head -1; }
app_runs() { [ -n "$(app_pid)" ]; }
app_gone() { [ -z "$(app_pid)" ]; }
server_gone() { [ -z "$(server_pid)" ]; }
server_ready() { server_status | jq -e .ready >/dev/null 2>&1; }
dialog_open() { [ "$(dialog_count)" = 1 ]; }
shows_button() {
  refresh || return 1
  # The one Live start/stop button: identifier live.start-stop; its label
  # still tells Start from Stop (the server's state).
  # shellcheck disable=SC2016 # the filter is jq source; $l is passed via --arg
  jqe -e --arg l "$1" 'any(.data.ui_elements[]; .ax_role=="AXButton" and (.identifier // "")=="live.start-stop" and .label==$l)' >/dev/null
}

finish() {
  echo "=== lifecycle result: $NPASS pass, $NFAIL fail in $(el) ==="
  [ "$NFAIL" -eq 0 ] && exit
  # The VM is deleted after the run: the app's log is the only trace of why.
  tail -n 40 "$HOME"/Library/Logs/SplashControl/splash-control.log
  exit 1
}

# must <seconds> <what> <command…> — poll until the command succeeds. Every step
# needs the one before it, so the first failure ends the run.
must() {
  local end=$((SECONDS+$1)) what=$2; shift 2
  until "$@"; do
    [ "$SECONDS" -lt "$end" ] || { fail "$what"; finish; }
    sleep 1
  done
  pass "$what"
}
same() { # <what> <expected> <actual>
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (expected '$2', got '$3')"; finish; fi
}

press() { must 10 "Live offers $1" shows_button "$1"; click_id live.start-stop; }

quit_with() { # <dialog button>
  local _
  timeout "$STEP_TO" peekaboo app quit --app "$APP" --no-remote >/dev/null 2>&1 &
  must 10 "quit asks what to do with the server" dialog_open
  for _ in 1 2 3; do
    dialog_press "$1"; sleep 1
    dialog_open || break
  done
  must 15 "app quit after '$1'" app_gone
}

step "preflight"
must 20 "server ready at start" server_ready
ensure_selected main.tab.live || finish

step "Stop and Start"
APP_PID=$(app_pid)
press Stop
must 15 "Stop ends the server" server_gone
# A stop asked for in the app is respected: nothing comes back on its own.
sleep 10
must 5 "server stays stopped 10 s after Stop" server_gone
press Start
must 20 "Start brings the server back" server_ready
must 10 "Live offers Stop again" shows_button Stop

step "stop while the server is still answering"
# The fake keeps answering /status for 4 s after SIGTERM: the stop asked for in
# the app must survive those last polls and the server must not come back.
touch "$SLOW_STOP"
press Stop
must 10 "Stop ends the server" server_gone
sleep 10
must 5 "server stays stopped 10 s after Stop" server_gone
rm -f "$SLOW_STOP"
press Start
must 20 "Start brings the server back" server_ready
must 10 "Live offers Stop again" shows_button Stop

step "server crash"
SRV_PID=$(server_pid)
kill -9 "$SRV_PID"
# Recovery, not a click: the server comes back by itself with a new pid,
# while the app stays the same process.
must 30 "server comes back by itself after a crash" server_ready
if [ "$(server_pid)" != "$SRV_PID" ]; then
  pass "recovery started a new server"
else
  fail "recovery started a new server"; finish
fi
same "app survived the crash" "$APP_PID" "$(app_pid)"

step "server that keeps ending"
# Two more ends, each recovers — attempts two and three of the window …
for _ in 1 2; do
  kill -9 "$(server_pid)"
  must 30 "server comes back by itself" server_ready
done
# … the fourth end does not: the limit holds and the app says so once.
kill -9 "$(server_pid)"
must 15 "the limit shows its dialog" dialog_open
dialog_press OK
sleep 10
must 10 "no server runs 10 s after the limit" server_gone
# A pressed Start resets the limit and the server comes back.
press Start
must 20 "server starts after Start" server_ready
must 10 "Live offers Stop again" shows_button Stop

step "a restarted server that ends before it is ready"
# Every start the recovery makes is refused by the start mode, so the server it
# starts never runs. Those ends are the next attempts of the window, not the end
# of the story: the limit still shows its dialog once.
echo fail >"$START_MODE"
kill -9 "$(server_pid)"
must 30 "the limit shows its dialog after starts that end early" dialog_open
dialog_press OK
echo ok >"$START_MODE"
# A pressed Start resets the count, so the server comes back.
press Start
must 20 "server starts after Start" server_ready
must 10 "Live offers Stop again" shows_button Stop

step "server that cannot start"
press Stop
must 15 "server stopped" server_gone
echo fail >"$START_MODE"
press Start
must 10 "the failing server was really started" test -e "$START_MODE.refused"
sleep 4
must 10 "Live offers Start after a failed start" shows_button Start
echo ok >"$START_MODE"
press Start
must 20 "server starts once the cause is gone" server_ready
must 10 "Live offers Stop again" shows_button Stop

step "start that gets no answer"
press Stop
must 15 "server stopped" server_gone
echo hang >"$START_MODE"
press Start
# The app's --help probe has a 10 s limit; the dialog must appear within 15 s.
must 15 "the blocked start shows its dialog" dialog_open
dialog_press OK
sleep 1
must 10 "no server runs after the blocked start" server_gone
echo ok >"$START_MODE"
press Start
must 20 "server starts once the hang is over" server_ready
must 10 "Live offers Stop again" shows_button Stop

step "quit and keep the server"
SRV_PID=$(server_pid)
quit_with "Keep Running"
sleep 3
same "server survived the quit" "$SRV_PID" "$(server_pid)"

step "open the app while the server runs"
open "$BUNDLE"
must 15 "app is running" app_runs
sleep 2
open "$BUNDLE"   # the second open brings up the window
must 10 "Live offers Stop" shows_button Stop
sleep 3
same "running server was taken over" "$SRV_PID" "$(server_pid)"
same "only one server" 1 "$(pgrep -f 'fake/splash serve' | wc -l | tr -d ' ')"
# An adopted server that ends is recovered like any other.
SRV_PID=$(server_pid)
kill -9 "$SRV_PID"
must 30 "adopted server comes back by itself" server_ready
same "still only one server" 1 "$(pgrep -f 'fake/splash serve' | wc -l | tr -d ' ')"

step "quit and stop the server"
quit_with "Stop Server & Quit"
must 15 "server stopped with the app" server_gone
same "no server left behind" "" "$(pgrep -f 'fake/splash serve')"

finish
