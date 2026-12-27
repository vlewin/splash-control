#!/usr/bin/env bash
# mcp-switch.sh — the switch an agent asked for, end to end in the VM.
#
# 1. Settings > App: the MCP switch on, so the listener runs on 127.0.0.1:9001.
# 2. The three JSON-RPC calls the MCP SDK makes, over curl: initialize,
#    notifications/initialized, then tools/call of load_model for an installed
#    fixture model that is not serving: the answer must be "accepted".
# 3. The Live tab's banner appears WITHOUT any click and shows both model ids,
#    then reaches the ready phase — the switching phase carries Stop, Undo only
#    exists once the new model serves and is ready (MCPBanner.swift).
# 4. Undo by identifier: the old model comes back, the banner is gone.
# 5. A second request while nothing runs is accepted again (AgentSwitchRunner's
#    one-switch flag is clear): asking for the serving model must refuse with
#    "already serving" — the switching check runs AFTER the alreadyLoaded one,
#    so that reason proves the flag is clear, and no second switch starts.
#
# The no-key rule: the app's key is the config's apiKey; empty means no key,
# and then no Authorization header is sent at all.
#
# Identifiers this flow needs: settings.mcp.toggle (the Settings > App switch)
# sits on the Toggle inside ZoomSwitch's accessibilityRepresentation, because
# an identifier on the row never reaches that element; live.banner.undo is on
# the banner's Undo button. The switch's presence is checked only on the
# Settings > App tree, never on the Live tab.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=helpers.sh
# shellcheck disable=SC1091 # helpers.sh is resolved relative to this script at runtime
. "$HERE/helpers.sh"

ENDPOINT="http://127.0.0.1:9001/mcp"
# The banner's caption names the agent; only the banner carries it, so it is
# the proof the banner is on (or off) screen.
AGENT_MARK="asked for this"
# vm-guest.sh installs these two fixture models; the config starts on FROM.
TO_DEFAULT="test/Beta-gguf:Q4"
READY_TIMEOUT=120   # a fixture restart is quick, but give it room
SWITCH_TIMEOUT=90   # the agent switch: restart + ready on the new model

# The config's key as the listener applies it: trimmed; empty means no header.
mcp_key() { jq -r '(.apiKey // "") | gsub("^\\s+|\\s+$"; "")' "$SPLASH_CONFIG" 2>/dev/null; }

# mcp_call <json> — one JSON-RPC call; prints the body (empty on a 202).
mcp_call() {
  local body=$1
  local auth=()
  local key
  key=$(mcp_key)
  [ -n "$key" ] && auth=(-H "Authorization: Bearer $key")
  curl -sS --max-time 10 ${auth[@]+"${auth[@]}"} \
    -H 'Content-Type: application/json' -d "$body" "$ENDPOINT" 2>/dev/null
}

mcp_status() { mcp_call '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"status","arguments":{}}}'; }

listener_up() { mcp_status | jq -e '.result.structuredContent' >/dev/null 2>&1; }

# helpers.sh has no ready-with-model helper, so the restore check reads
# /status through server_status itself: ready AND instance.model contains it.
server_ready_with() { # <model id>
  local j; j=$(server_status) || return 1
  [ -n "$j" ] || return 1
  jq -e --arg m "$1" '
      (.ready == true)
      and ((.instance.model // "") | contains($m))
    ' <<<"$j" >/dev/null 2>&1
}

wait_listener() { # <seconds> — the listener answers, or not
  local waited=0
  while [ "$waited" -lt "$1" ]; do
    listener_up && return 0
    sleep 2; waited=$((waited + 2))
  done
  return 1
}

mcp_load() { # <model id> — tools/call load_model; prints the answer JSON
  mcp_call "$(jq -cn --arg m "$1" \
    '{jsonrpc:"2.0",id:1,method:"tools/call",params:{name:"load_model",arguments:{model:$m}}}')"
}

# The two model ids the banner must show: the config's model and the target.
# The hero line shows the serving id in every phase, so the ids alone prove
# nothing — the banner is proven by its agent caption plus both ids.
banner_shows() { # <from> <to> — caption + both ids in the tree, in the window
  local waited=0 from=$1 to=$2
  ensure_selected main.tab.live || return 1
  while [ "$waited" -lt "$SWITCH_TIMEOUT" ]; do
    refresh || true
    local text
    text=$(live_text)
    if grep -qF -- "$AGENT_MARK" <<<"$text" && grep -qF -- "$from" <<<"$text" &&
      grep -qF -- "$to" <<<"$text"; then
      return 0
    fi
    sleep 2; waited=$((waited + 2))
  done
  return 1
}

# The ready phase is what puts Undo on the banner: its title reads "<to> is
# running" and its caption names the model to go back to. The switching phase
# also names the agent, so the caption is what tells the two apart.
wait_ready() { # <from> <to>
  local waited=0 from=$1 to=$2 text
  ensure_selected main.tab.live || return 1
  while [ "$waited" -lt "$SWITCH_TIMEOUT" ]; do
    refresh || true
    text=$(live_text)
    grep -qF -- "is running" <<<"$text" && grep -qF -- "back to" <<<"$text" && return 0
    sleep 2; waited=$((waited + 2))
  done
  return 1
}

# Live shows the serving model without its publisher ("test/Alpha-gguf:Q4" ->
# "Alpha-gguf:Q4"), and the hero line shows the serving id in any phase, so a
# bare model-id grep proves nothing: the banner is on screen only while its
# agent caption is there.
banner_gone() { # <from> <to> — neither base id nor the agent caption survives
  local waited=0 from=${1##*/} to=${2##*/}
  while [ "$waited" -lt "$SWITCH_TIMEOUT" ]; do
    refresh || true
    local text
    text=$(live_text)
    if ! grep -qF -- "$AGENT_MARK" <<<"$text" && ! grep -qF -- "$to" <<<"$text"; then
      return 0
    fi
    sleep 2; waited=$((waited + 2))
  done
  return 1
}

# --- preflight ---------------------------------------------------------------
step "preflight"
APP_PID=$(pgrep -f "$APP_PAT" | head -1)
[ -n "$APP_PID" ] || { echo "FAIL: app not running"; exit 2; }
ORIG=$(config_model)
[ -n "$ORIG" ] || { echo "FAIL: no model in $SPLASH_CONFIG"; exit 2; }
echo "config model: $ORIG"

# --- 1. the switch on, in Settings > App, by identifier ----------------------
# The toggle's presence can only be decided AFTER navigating to Settings > App:
# a tree read on the Live tab never shows the card, so has_id there is a false
# negative.
step "Settings > App: the MCP switch on"
TOGGLE_ID=settings.mcp.toggle
TOGGLE_PRESSED=0
if ! (ensure_selected main.tab.settings && ensure_selected settings.tab.app); then
  fail "navigation to Settings > App"; exit 1
fi
refresh || { fail "tree read before the toggle"; exit 1; }
if ! has_id "$TOGGLE_ID"; then
  # Evidence for the next reader: what the tree does carry around the card.
  echo "  identifiers in this tree: $(jqe '[.data.ui_elements[] | select(((.identifier // "") | startswith("settings.")) or ((.identifier // "") | startswith("live."))) | .identifier] | join(", ")')"
  fail "'$TOGGLE_ID' not in the Settings > App tree"; exit 1
fi
if ! listener_up; then
  TOGGLE_PRESSED=1
  click_id "$TOGGLE_ID" || { fail "toggle click"; exit 1; }
fi
if wait_listener 20; then pass "the listener answers on $ENDPOINT"
else fail "the listener never answered after the switch"; exit 1; fi

# --- 2. the SDK's three calls over HTTP, then load_model ---------------------
step "initialize + notifications/initialized"
INIT=$(mcp_call '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"curl","version":"0"}}}')
if jq -e '.result.protocolVersion' >/dev/null 2>&1 <<<"$INIT"; then
  pass "initialize answered ($(jq -r '.result.protocolVersion' <<<"$INIT"))"
else
  fail "initialize did not answer: ${INIT:0:200}"
fi
NOTIF=$(mcp_call '{"jsonrpc":"2.0","method":"notifications/initialized"}')
# A notification is answered with HTTP 202 and an empty body; nothing to parse.
pass "notifications/initialized sent (answer: '${NOTIF:-empty}')"

step "load_model is accepted"
MODELS=$(mcp_call '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_models","arguments":{}}}' |
  jq -r '.result.structuredContent.models[]?' 2>/dev/null)
FROM=$ORIG
TO=""; SERVE=$(mcp_status | jq -r '.result.structuredContent.serving // ""')
for m in $MODELS; do
  [ "$m" = "$SERVE" ] && continue
  TO=$m; break
done
[ -n "$TO" ] || TO=$TO_DEFAULT   # the VM knows both fixture models anyway
echo "serving: ${SERVE:-none} · asking for: $TO"
ANSWER=$(mcp_load "$TO")
STATUS=$(jq -r '.result.structuredContent.status // .error.message // "?"' <<<"$ANSWER")
if [ "$STATUS" = accepted ]; then
  pass "load_model '$TO' accepted"
else
  fail "load_model '$TO' not accepted (status: $STATUS) — ${ANSWER:0:200}"
fi

# --- 3. the banner appears by itself, on the Live tab ------------------------
step "the banner appears without a click, showing both model ids"
if banner_shows "$FROM" "$TO"; then
  pass "the Live tab shows '$FROM' and '$TO' with no click from this script"
else
  fail "no banner with both model ids within ${SWITCH_TIMEOUT}s"
fi

# --- 4. Undo by identifier: the old model back, the banner gone --------------
step "Undo by identifier"
if wait_ready "$FROM" "$TO"; then
  if has_id live.banner.undo; then
    click_id live.banner.undo
    pass "Undo pressed (live.banner.undo)"
  else
    fail "live.banner.undo not in the tree although the ready phase is on screen"
  fi
else
  fail "the banner never reached the ready phase within ${SWITCH_TIMEOUT}s (no Undo yet)"
fi
NEW=$(config_model)
if [ "$NEW" = "$FROM" ]; then pass "config model back on '$FROM'"
else fail "config model not restored ($NEW)"; fi
# The restore restarts the server: wait until it serves the old model again,
# so the VM is left in the state it started in.
waited=0
while [ "$waited" -lt "$READY_TIMEOUT" ]; do
  server_ready_with "$FROM" && break
  sleep 3; waited=$((waited + 3))
done
if server_ready_with "$FROM"; then pass "server ready on '$FROM' again"
else fail "server not ready on '$FROM' after Undo (${READY_TIMEOUT}s)"; fi
if banner_gone "$FROM" "$TO"; then pass "the banner is gone"
else fail "banner text still on screen"; fi

# --- 5. the one-switch flag is clear ------------------------------------------
step "a second request while nothing runs"
SERVE2=$(mcp_status | jq -r '.result.structuredContent.serving // ""')
[ -n "$SERVE2" ] || SERVE2=$FROM
ANSWER2=$(mcp_load "$SERVE2")
S2=$(jq -r '.result.structuredContent.status // .error.message // "?"' <<<"$ANSWER2")
R2=$(jq -r '.result.structuredContent.reason // ""' <<<"$ANSWER2")
if [ "$S2" = refused ] && grep -qi 'already serving' <<<"$R2"; then
  pass "the flag is clear: the second request refused as 'already serving', not as 'switching'"
else
  fail "second request for '$SERVE2': status=$S2 reason=$R2"
fi

# --- leave the switch the way it was ------------------------------------------
if [ "$TOGGLE_PRESSED" = 1 ]; then
  step "toggle back off"
  if ensure_selected main.tab.settings && ensure_selected settings.tab.app &&
    refresh && click_id "$TOGGLE_ID"; then
    : # clicked; the listener check below is the verdict
  else
    fail "toggle off click failed"
  fi
  if listener_up; then
    fail "the listener still answers after the toggle off"
  else
    pass "the listener is down again"
  fi
fi

echo "=== mcp-switch result: $NPASS pass, $NFAIL fail in $(el) ==="
[ "$NFAIL" -eq 0 ] && exit 0 || exit 1