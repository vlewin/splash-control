#!/usr/bin/env bash
# helpers.sh — shared helpers for the Tests/UI flows. Sourced, not executed.
#
# Server discovery: NEVER `pgrep -f 'splash serve'` — it matches ANY process
# whose command line contains the text (an orchestrator shell wrapper was once
# picked while the real server had a different pid). The server is the process
# LISTENING on the configured port.
#
# Observed process shape: the port listener is the python `server.server`
# process; the `splash serve-native` engine is its CHILD (found via
# ps -o ppid=), not its parent. Both pids are reported.

SPLASH_CONFIG="${SPLASH_CONFIG:-$HOME/Library/Application Support/SplashControl/splash-control-config.json}"
# Where the app writes its channels (SplashLog.logDirectory); used for failure evidence.
SPLASH_LOG="${SPLASH_LOG_DIR:-$HOME/Library/Logs/SplashControl/splash-control.log}"

APP=com.vlewin.splash-control   # bundle id: Resources/Info.plist CFBundleIdentifier
# shellcheck disable=SC2034 # consumed by the flows that source this file
APP_PAT='dist/Splash.app/Contents/MacOS/SplashControl'
STEP_TO=${STEP_TO:-20}   # per peekaboo call timeout (s)
# shellcheck disable=SC2034 # consumed by the flows that source this file
MAIN_TABS='main.tab.live main.tab.metrics main.tab.statistics main.tab.logs main.tab.clients main.tab.settings main.tab.info'
# shellcheck disable=SC2034 # consumed by the flows that source this file
SUB_TABS='settings.tab.model settings.tab.memory settings.tab.compute settings.tab.storage settings.tab.network settings.tab.app settings.tab.cli'

T0=$SECONDS
NPASS=0; NFAIL=0; NSKIP=0

server_port() {
  jq -r '.port // empty' "$SPLASH_CONFIG" 2>/dev/null
}

# server_pid — pid LISTENING on the configured port (the python server).
server_pid() {
  local port
  port=$(server_port) || return 1
  [ -n "$port" ] || return 1
  lsof -nP -iTCP:"$port" -sTCP:LISTEN -t 2>/dev/null | head -1
}

# server_native_pid — the `splash serve-native` engine pid belonging to the
# listener: the serve-native process whose ppid is the listener pid.
server_native_pid() {
  local lp p pid
  lp=$(server_pid) || return 1
  [ -n "$lp" ] || return 1
  for pid in $(pgrep -f 'splash serve-native' 2>/dev/null); do
    p=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    if [ "$p" = "$lp" ]; then echo "$pid"; return 0; fi
  done
  # Fallback: a serve-native process with no discoverable listener relation.
  pgrep -f 'splash serve-native' 2>/dev/null | head -1
}

# server_status — /status JSON (empty on failure).
server_status() {
  local port
  port=$(server_port) || return 1
  curl -sS --max-time 5 "http://127.0.0.1:${port}/status" 2>/dev/null
}

# server_idle — exit 0 when the server is idle: active_requests empty AND all
# live gauges 0 (absent counts as 0; draining is bool, false counts as 0).
# Never metrics.current_*_batch or frontend.active (not live gauges).
server_idle() {
  local j
  j=$(server_status) || return 1
  [ -n "$j" ] || return 1
  jq -e '
      (.active_requests | length == 0)
      and ((.scheduler.prefilling       // 0) == 0)
      and ((.scheduler.decoding         // 0) == 0)
      and ((.scheduler.queued           // 0) == 0)
      and ((.scheduler.waiting_mask     // 0) == 0)
      and ((.scheduler.waiting_prefix   // 0) == 0)
      and ((.scheduler.waiting_resources// 0) == 0)
      and ((.admission.waiting          // 0) == 0)
      and ((.admission.waiting_memory   // 0) == 0)
      and ((.admission.waiting_concurrency// 0) == 0)
      and ((.admission.suspended        // 0) == 0)
      and ((.admission.draining         // 0) == 0)
    ' <<<"$j" >/dev/null 2>&1
}

# config_model — the model string saved in the SplashControl config file.
config_model() {
  jq -r '.model // empty' "$SPLASH_CONFIG" 2>/dev/null
}

el() { echo "$((SECONDS-T0))s"; }
# Labels are echoed once here so a flow passes the assertion text, not the tag.
pass() { echo "PASS: $*"; NPASS=$((NPASS+1)); }
fail() { echo "FAIL: $*"; NFAIL=$((NFAIL+1)); }
skip() { echo "SKIP: $*"; NSKIP=$((NSKIP+1)); }
step() { echo "--- [$(el)] $*"; }

# --- tree helpers -----------------------------------------------------------
# Clicks can report INTERACTION_FAILED although the click landed (Peekaboo
# quirk), so every click is confirmed from a fresh tree read, and reads are
# retried while the app is busy.
TREE=""; SNAP=""
read_tree() {
  TREE=$(timeout "$STEP_TO" peekaboo see --tree --no-screenshot --json --no-remote \
    --depth 15 --app "$APP" 2>/dev/null) || return 1
  [ -n "$TREE" ] || return 1
  jq -e '.success == true' <<<"$TREE" >/dev/null 2>&1 || return 1
  SNAP=$(jq -r '.data.snapshot_id' <<<"$TREE")
}
jqe() { jq -r "$@" <<<"$TREE"; }

# click <label> — needs a fresh tree. The exit code is ignored on purpose: a
# click can report INTERACTION_FAILED although it landed. UI_REAL_CLICKS=1 moves
# the real mouse, for a VM nobody is using.
click() {
  local opts=()
  [ "${UI_REAL_CLICKS:-0}" = 1 ] && opts=(--no-remote --foreground --input-strategy synthOnly)
  timeout "$STEP_TO" peekaboo click "$1" --app "$APP" --snapshot "$SNAP" ${opts[@]+"${opts[@]}"} >/dev/null 2>&1 || true
}

# --- accessibility-identifier lookups ---------------------------------------
# Controls carry identifiers set in Swift (FixedSegmented's `identifiers:` /
# `.accessibilityIdentifier` at the call site): the tab-bar segments
# (main.tab.*, settings.tab.*), live.start-stop, settings.discard,
# settings.restart-server, settings.model.picker, settings.memory.verdict.
# Menu items and dialog buttons are system elements without identifiers and
# stay looked up by text.

has_id() { # <identifier> — is a control with this identifier in the tree?
  # shellcheck disable=SC2016 # the filter is jq source; $id is passed via --arg
  jqe -e --arg id "$1" 'any(.data.ui_elements[]; .identifier == $id)' >/dev/null
}

# click_id <identifier> — needs a fresh tree. Peekaboo's query matches the
# identifier too.
click_id() {
  has_id "$1" || { fail "no element with identifier '$1' in tree"; return 1; }
  click "$1"
}

refresh() { # tree reads fail transiently while the app is busy; retry
  local n
  for n in 1 2 3 4 5; do read_tree && return 0; sleep 2; done
  return 1
}

sel_of() { # <identifier> -> 1/0/missing  (selection is is_selected)
  # shellcheck disable=SC2016 # the filter is jq source; $id is passed via --arg
  jqe --arg id "$1" '
    [.data.ui_elements[] | select(.ax_role=="AXRadioButton" and (.identifier // "")==$id)]
    | if length==0 then "missing" else (if .[0].is_selected == true then 1 else 0 end | tostring) end'
}

ensure_selected() { # <identifier> — click a radio tab and CONFIRM via the tree
  local id=$1 s try
  s=$(sel_of "$id")
  [ "$s" = missing ] && { fail "'$id' not in tree"; return 1; }
  [ "$s" = 1 ] && return 0
  for try in 1 2; do
    # An element click needs an explicit --snapshot: in --no-remote
    # (in-process) mode the "latest snapshot" does not persist across CLI
    # invocations, and a fresh tree read publishes a usable one.
    refresh || { fail "tree read failed before click '$id'"; return 1; }
    click_id "$id"
    refresh || { fail "tree read failed after click '$id'"; return 1; }
    [ "$(sel_of "$id")" = 1 ] && return 0
  done
  fail "tab '$id' never became selected"
  return 1
}

# The model picker: the element carrying settings.model.picker (SelectField).
picker_label() {
  jqe '[.data.ui_elements[] | select((.identifier // "") == "settings.model.picker")] | .[0].label // empty'
}
menu_items() { jqe '[.data.ui_elements[] | select(.ax_role=="AXMenuItem") | .label] | .[]'; }
menu_open() { [ "$(jqe '[.data.ui_elements[] | select(.ax_role=="AXMenuItem")] | length')" != 0 ]; }

close_menu() { # Escape (background press needs a fresh snapshot receipt), confirm gone
  local try
  for try in 1 2; do
    refresh || return 1
    timeout "$STEP_TO" peekaboo press escape --app "$APP" --snapshot "$SNAP" >/dev/null 2>&1
    refresh || return 1
    menu_open || return 0
  done
  fail "picker menu did not close with Escape"
  return 1
}

open_picker() { # open the model picker menu, confirm items appeared
  local try
  for try in 1 2; do
    refresh || { fail "tree read failed before opening picker"; return 1; }
    [ -n "$(picker_label)" ] || { fail "model picker (settings.model.picker) not found"; return 1; }
    click_id settings.model.picker
    refresh || { fail "tree read failed after opening picker"; return 1; }
    menu_open && return 0
    echo "  picker open not confirmed (try $try)"
  done
  fail "picker menu never opened"
  return 1
}

select_item() { # <title> — menu must be open; click by exact title, confirm
  local title=$1 try
  if [ "$(menu_items | grep -Fxc -- "$title" || true)" != 1 ]; then
    fail "picker title '$title' not found among $(menu_items | wc -l | tr -d ' ') items"
    close_menu
    return 1
  fi
  for try in 1 2; do
    refresh || { fail "tree read failed before select '$title'"; close_menu; return 1; }
    click "$title"
    # The menu can linger in the tree for a beat after the click landed;
    # re-read patiently before judging (a premature read caused a false FAIL).
    local ok=0
    for _ in 1 2 3 4 5; do
      sleep 1; refresh || true
      if ! menu_open && [ "$(picker_label)" = "$title" ]; then ok=1; break; fi
    done
    [ "$ok" = 1 ] && return 0
    echo "  select '$title' not confirmed (try $try)"
    if menu_open; then close_menu || return 1; open_picker || return 1; else break; fi
  done
  fail "picker never landed on '$title' (now: '$(picker_label)')"
  return 1
}

switch_to() { # <title> — select a model title (opens the picker if needed)
  local title=$1
  menu_open || open_picker || return 1
  select_item "$title" || return 1
}

restart_bar_present() { # "Restart Server" button (settings.restart-server) = pending-change bar; poll (the bar animates in)
  local try n
  for try in 1 2 3 4 5; do
    n=$(jqe '[.data.ui_elements[] | select(.ax_role=="AXButton" and (.identifier // "")=="settings.restart-server")] | length')
    [ "${n:-0}" -ge 1 ] && return 0
    sleep 1; refresh || true
  done
  return 1
}

live_text() { # every value+label in the tree, newline-joined
  jqe '[.data.ui_elements[] | (.value//"") + " " + (.label//"")] | join("\n")'
}

live_shows() { # <model id> — Live shows the id without its publisher; it lags a restart
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    refresh && grep -qF -- "${1##*/}" <<<"$(live_text)" && return 0
    sleep 1
  done
  return 1
}

# The app asks "Replace the running model?" via NSAlert.runModal(). That blocks
# the AX press, so Peekaboo may press twice and stack a second alert. Cancel the
# extras (topmost first) and confirm exactly one.
# A VM grants no Apple Events, so real-click mode uses Peekaboo's dialog commands.
# Reads one `peekaboo dialog list` answer on stdin. Prints the number of dialogs,
# or exits 2 when the answer is not a reading at all. Separated from the call so
# the recorded answers can be checked without a VM (dialog-count.sh).
dialog_count_answer() {
  local out code msg
  out=$(cat)
  if jq -e '.success == true' >/dev/null 2>&1 <<<"$out"; then
    jq '[.data | select(.subrole == "AXDialog")] | length' <<<"$out"
    return 0
  fi
  code=$(jq -r '.error.code // ""' <<<"$out")
  msg=$(jq -r '.error.message // ""' <<<"$out")
  # "No dialog matched" is the alert being gone: a reading of zero, not a fault.
  if [ "$code" = "INTERACTION_FAILED" ] &&
    [ "$msg" = "No dialog matched the selected target." ]; then
    echo 0
    return 0
  fi
  head -3 <<<"$out" >&2
  return 2
}

dialog_count() {
  if [ "${UI_REAL_CLICKS:-0}" = 1 ]; then
    # `see` reads the main window, never the alert. This finds one dialog at most.
    local out
    out=$(timeout "$STEP_TO" peekaboo dialog list --app "$APP" --json --no-remote 2>&1) || true
    printf '%s' "$out" | dialog_count_answer
    return
  fi
  osascript -e "tell application \"System Events\" to tell (first process whose bundle identifier is \"$APP\") to count (windows whose subrole is \"AXDialog\")" 2>/dev/null
}
dialog_press() {
  if [ "${UI_REAL_CLICKS:-0}" = 1 ]; then
    # Peekaboo often reports an error although the press worked, so the caller
    # judges by the dialog itself. The message is kept for a real failure.
    PRESS_ERR=$(timeout "$STEP_TO" peekaboo dialog click --button "$1" --app "$APP" --foreground --no-remote 2>&1 >/dev/null)
    return
  fi
  timeout 15 osascript -e "tell application \"System Events\" to tell (first process whose bundle identifier is \"$APP\") to click button \"$1\" of (first window whose subrole is \"AXDialog\")" >/dev/null 2>&1
}
confirm_restart() {
  local c n unread=0
  # n: loop counter. An unreadable answer is retried, never read as zero.
  for n in 1 2 3 4 5; do
    c=$(dialog_count) || { unread=$((unread + 1)); c=""; sleep 1; continue; }
    [ "${c:-0}" -ge 1 ] && break
    sleep 1
  done
  if [ "$unread" -ge 5 ]; then
    fail "dialogs could not be read"
    return 1
  fi
  if [ "${c:-0}" -lt 1 ]; then
    # Evidence for a failure here, before anything is thrown away: the tool's
    # own version, what `dialog list` really answered, the app's windows and
    # the tail of the app's log.
    echo "  --- no dialog seen; evidence"
    timeout 20 peekaboo --version 2>&1 | head -2 | sed 's/^/  peekaboo: /'
    timeout "$STEP_TO" peekaboo dialog list --app "$APP" --json --no-remote 2>&1 |
      tail -5 | sed 's/^/  dialog list: /'
    local windows
    windows=$(timeout "$STEP_TO" peekaboo see --app "$APP" --no-screenshot --json --no-remote 2>&1 |
      jq -r 'if .success then (.data.windows[]? | "  window: \(.title // "?") \(.subrole // "")")
             else "  window: see failed \(.error.code // .error.message // "?")" end' 2>/dev/null)
    if [ -n "$windows" ]; then
      echo "$windows"
    else
      echo "  window: none listed and no error text"
    fi
    tail -20 "$SPLASH_LOG" 2>/dev/null | sed 's/^/  log: /'
    fail "confirmation dialog never appeared"
    return 1
  fi
  echo "  dialogs open: $c"
  while [ "$c" -gt 1 ]; do
    dialog_press Cancel; sleep 1; n=$(dialog_count)
    [ "${n:-$c}" -lt "$c" ] || { fail "extra dialog did not close"; return 1; }
    c=$n
  done
  # Press again only while the dialog is still open: the first press can get
  # lost on a busy machine.
  for n in 1 2 3; do
    dialog_press "Restart Anyway"; sleep 1; c=$(dialog_count)
    [ "$c" = 0 ] && break
  done
  [ "$c" = 0 ] || { fail "dialog still open after confirm: ${PRESS_ERR:-}"; return 1; }
  pass "restart confirmed once"
  return 0
}