#!/usr/bin/env bash
# switch-model.sh — Settings → Model switch + restore flow.
#
# Usage:
#   switch-model.sh --to "<model title as shown in the picker>"
#                   [--allow-server-restart] [--now] [--dry-run]
#                   [--idle-timeout 600]
#
# Modes:
#   (default, no flags)  GUARDED: read-only. Verifies the target title exists
#                        in the picker menu, changes NOTHING, exits 6.
#                        (The picker writes the config file the moment a title
#                        is selected — ConfigStore.setModel — so a guarded run
#                        must not select at all; the guard trips before step 4.)
#   --dry-run            select --to, assert the restart bar appears, re-select
#                        the original title, assert the bar disappears. Never
#                        presses Restart. Exits 0.
#   --allow-server-restart  the full flow: select, assert bar, wait idle
#                        (unless --now), press "Restart Server", wait for a new
#                        server pid + /status ready + the model, then RESTORE
#                        the original model the same way and assert it is back.
#                        Exits 0 only if every step passes.
#
# Exit codes: 0 pass · 1 assertion failure · 5 NOT_IDLE · 6 GUARDED · 2 usage/preflight.
#
# Idle probe: /status active_requests empty AND scheduler/admission gauges all
# 0 (absent counts as 0). Never metrics.current_*_batch or frontend.active.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=helpers.sh
# shellcheck disable=SC1091 # helpers.sh is resolved relative to this script at runtime
. "$HERE/helpers.sh"

IDLE_TIMEOUT=600     # --idle-timeout
RESTART_TIMEOUT=900  # 15 min for a model reload + ready

TO=""; DRY=0; ALLOW=0; NOW=0
while [ $# -gt 0 ]; do
  case "$1" in
    --to) TO=${2:-}; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --allow-server-restart) ALLOW=1; shift ;;
    --now) NOW=1; shift ;;
    --idle-timeout) IDLE_TIMEOUT=${2:-}; shift 2 ;;
    *) echo "unknown arg: $1"; exit 2 ;;
  esac
done
[ -n "$TO" ] || { echo "usage: switch-model.sh --to \"<picker title>\" [--allow-server-restart] [--now] [--dry-run] [--idle-timeout N]"; exit 2; }
[ "$ALLOW" = 1 ] && [ "$DRY" = 1 ] && { echo "FAIL: --dry-run and --allow-server-restart are mutually exclusive"; exit 2; }

wait_idle() { # poll /status every 2 s up to $IDLE_TIMEOUT; exit 5 on timeout
  local waited=0
  if [ "$NOW" = 1 ]; then pass "idle-wait skipped (--now)"; return 0; fi
  step "waiting for idle (max ${IDLE_TIMEOUT}s)"
  while true; do
    if server_idle; then pass "server idle after ${waited}s"; return 0; fi
    if [ "$waited" -ge "$IDLE_TIMEOUT" ]; then
      echo "NOT_IDLE: server still busy after ${waited}s"
      exit 5
    fi
    sleep 2; waited=$((waited+2))
  done
}

server_ready_with() { # <model id> — /status ready AND instance.model contains it
  local j; j=$(server_status) || return 1
  [ -n "$j" ] || return 1
  jq -e --arg m "$1" '
      (.ready == true)
      and ((.instance.model // "") | contains($m))
    ' <<<"$j" >/dev/null 2>&1
}

wait_ready() { # <expect model id> — new listener pid AND /status ready + model
  local expect=$1 waited=0 pid
  step "waiting for new server + ready (max ${RESTART_TIMEOUT}s)"
  while [ "$waited" -lt "$RESTART_TIMEOUT" ]; do
    pid=$(server_pid)
    if [ -n "$pid" ] && [ "$pid" != "$SRV_PID" ] && server_ready_with "$expect"; then
      NEW_SRV_PID=$pid
      return 0
    fi
    sleep 5; waited=$((waited+5))
  done
  fail "server not ready with '$expect' after ${waited}s"
  return 1
}

restore_tabs() {
  if [ "$MAIN_SEL" = Settings ] && [ -n "$SUB_SEL" ]; then
    { ensure_selected Settings && ensure_selected "$SUB_SEL"; } || echo "  WARN: restore sub-tab unconfirmed"
  elif [ -n "$MAIN_SEL" ]; then
    ensure_selected "$MAIN_SEL" || echo "  WARN: restore main tab unconfirmed"
  fi
}

# --- 1. Preflight ----------------------------------------------------------
step "preflight"
APP_PID=$(pgrep -f "$APP_PAT" | head -1)
SRV_PID=$(server_pid); SRV_NATIVE=$(server_native_pid); SRV_PORT=$(server_port)
ORIG_MODEL=$(config_model)
[ -n "$APP_PID" ] || { echo "FAIL: app not running"; exit 2; }
[ -n "$SRV_PID" ] || { echo "FAIL: nothing listening on port $SRV_PORT"; exit 2; }
[ -n "$ORIG_MODEL" ] || { echo "FAIL: no model in $SPLASH_CONFIG"; exit 2; }
echo "app pid=$APP_PID server pid=$SRV_PID (native=$SRV_NATIVE) port=$SRV_PORT"
echo "config model: $ORIG_MODEL"

refresh || { echo "FAIL: cannot read tree"; exit 2; }
MAIN_SEL=""; for t_ in $MAIN_TABS; do [ "$(sel_of "$t_")" = 1 ] && MAIN_SEL=$t_; done
SUB_SEL=""
[ "$MAIN_SEL" = Settings ] && for t_ in $SUB_TABS; do [ "$(sel_of "$t_")" = 1 ] && SUB_SEL=$t_; done
echo "initial tab: main=$MAIN_SEL sub=${SUB_SEL:-none}"

# --- 2. Navigate to Settings → Model ---------------------------------------
step "navigate to Settings → Model"
if ensure_selected Settings && ensure_selected Model; then
  pass "on Settings → Model (is_selected confirmed)"
else
  echo "FAIL: navigation"; restore_tabs; exit 1
fi

PICKER_TITLE=$(picker_label)
echo "picker shows: $PICKER_TITLE"
if [ "$TO" = "$PICKER_TITLE" ]; then
  pass "'--to' is already the selected model — nothing to do"
  restore_tabs
  exit 0
fi

# --- 3. Guard check BEFORE any select: picking a title writes the config
# file immediately (ConfigStore.setModel), so the no-flag mode must not select.
if [ "$ALLOW" != 1 ] && [ "$DRY" != 1 ]; then
  step "GUARDED: verify '$TO' exists read-only, change nothing"
  if open_picker; then
    if [ "$(menu_items | grep -Fxc -- "$TO" || true)" = 1 ]; then
      pass "target title '$TO' exists in the picker menu"
    else
      echo "FAIL: title '$TO' not in picker; options:"; menu_items | sed 's/^/    /'
      close_menu; restore_tabs; exit 1
    fi
    close_menu || true
  fi
  NEW_MODEL=$(config_model)
  if [ "$NEW_MODEL" = "$ORIG_MODEL" ]; then
    pass "config model untouched ($ORIG_MODEL)"
  else
    fail "config model changed ($ORIG_MODEL -> $NEW_MODEL)"
  fi
  SRV_PID2=$(server_pid)
  if [ "$SRV_PID2" = "$SRV_PID" ]; then
    pass "server pid untouched ($SRV_PID2)"
  else
    fail "server pid changed ($SRV_PID -> $SRV_PID2)"
  fi
  echo "GUARDED: model switch would restart the server; rerun with --allow-server-restart (or --dry-run to test select/revert without restarting)"
  echo "=== guarded result: no change made in $(el) ==="
  restore_tabs
  exit 6
fi

# --- 4. Select --to, assert the restart bar --------------------------------
# Wait before selecting: the select already writes the config file.
[ "$ALLOW" = 1 ] && wait_idle
step "select '$TO'"
if ! switch_to "$TO"; then
  close_menu; restore_tabs; exit 1
fi
pass "selected '$TO' (picker now: '$(picker_label)')"

step "assert restart bar"
if restart_bar_present; then
  pass "restart bar visible ('Restart Server' button in tree)"
else
  fail "restart bar not visible after select"
  # Recovering via the bar's Discard button is forbidden (guarded); the
  # dry-run revert below handles this mode. Otherwise leave state, report.
  restore_tabs
  exit 1
fi

# --- 5. dry-run: revert the select ------------------------------------------
if [ "$DRY" = 1 ]; then
  step "dry-run: revert to '$PICKER_TITLE'"
  if switch_to "$PICKER_TITLE"; then
    pass "re-selected original"
    refresh || true
    if restart_bar_present; then
      fail "restart bar still visible after revert"
    else
      pass "restart bar gone after revert"
    fi
  fi
  NEW_MODEL=$(config_model)
  if [ "$NEW_MODEL" = "$ORIG_MODEL" ]; then
    pass "config model unchanged ($ORIG_MODEL)"
  else
    fail "config model changed to $NEW_MODEL"
  fi
  SRV_PID2=$(server_pid)
  if [ "$SRV_PID2" = "$SRV_PID" ]; then
    pass "server pid unchanged ($SRV_PID2)"
  else
    fail "server pid changed ($SRV_PID -> $SRV_PID2)"
  fi
  restore_tabs
  echo "=== dry-run result: $NPASS pass, $NFAIL fail in $(el) ==="
  [ "$NFAIL" -eq 0 ] && exit 0 || exit 1
fi

# --- 6. --allow-server-restart: idle wait, Restart Server, verify, restore --
wait_idle

NEW_MODEL=$(config_model)   # the picker select already saved it
[ -n "$NEW_MODEL" ] && [ "$NEW_MODEL" != "$ORIG_MODEL" ] \
  || { fail "config model is still $ORIG_MODEL after select"; exit 1; }
echo "switching to: $NEW_MODEL"

step "press 'Restart Server'"
refresh || { fail "tree read failed before restart"; exit 1; }
timeout "$STEP_TO" peekaboo click "Restart Server" --app "$APP" --snapshot "$SNAP" >/dev/null 2>&1
pass "Restart Server dispatched"
confirm_restart || { restore_tabs; exit 1; }

if wait_ready "$NEW_MODEL"; then
  pass "new server pid $NEW_SRV_PID ready, /status instance.model contains '$NEW_MODEL'"
else
  restore_tabs; exit 1
fi

step "assert Live tab shows the model"
if ensure_selected Live; then
  if live_shows "$NEW_MODEL"; then
    pass "Live tab shows '${NEW_MODEL##*/}'"
  else
    fail "Live tab does not show '${NEW_MODEL##*/}'"
  fi
fi

step "RESTORE: back to '$PICKER_TITLE'"
if ensure_selected Settings && ensure_selected Model && switch_to "$PICKER_TITLE"; then
  pass "re-selected original in picker"
else
  fail "could not re-select original model"; restore_tabs; exit 1
fi
wait_idle
refresh || true
SRV_PID=$NEW_SRV_PID   # the restore restart must replace THIS pid
if restart_bar_present; then
  step "press 'Restart Server' (restore)"
  timeout "$STEP_TO" peekaboo click "Restart Server" --app "$APP" --snapshot "$SNAP" >/dev/null 2>&1
  pass "Restart Server dispatched (restore)"
  confirm_restart || { restore_tabs; exit 1; }
else
  fail "restart bar missing before restore restart"
fi
if wait_ready "$ORIG_MODEL"; then
  pass "server back on '$ORIG_MODEL' (pid $NEW_SRV_PID)"
else
  restore_tabs; exit 1
fi
FINAL_MODEL=$(config_model)
if [ "$FINAL_MODEL" = "$ORIG_MODEL" ]; then
  pass "config model restored ($ORIG_MODEL)"
else
  fail "config model not restored ($FINAL_MODEL)"
fi
if ensure_selected Live; then
  if live_shows "$ORIG_MODEL"; then
    pass "Live tab shows '${ORIG_MODEL##*/}' again"
  else
    fail "Live tab does not show '${ORIG_MODEL##*/}'"
  fi
fi
restore_tabs

echo "=== switch result: $NPASS pass, $NFAIL fail in $(el) ==="
[ "$NFAIL" -eq 0 ] && exit 0 || exit 1