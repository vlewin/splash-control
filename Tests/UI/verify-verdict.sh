#!/usr/bin/env bash
# verify-verdict.sh — Settings → Memory verdict layout check via Peekaboo.
# Asserts from the accessibility tree (state), not pixels:
#   (a) the verdict box (settings.memory.verdict, one combined element)
#       sits ABOVE the "Context Window" row label
#   (b) full-width box: the box's left edge and width match the "Memory
#       budget" bar element within 12 pt each side
#   (c) the box text carries a verdict word ("fits in RAM", ...)
# Read-only: only main-tab / sub-tab radio navigation. Exit 0 = all assertions
# pass, 1 = fail.
# Negative control: INVERT=1 flips assertion (a) and must FAIL with exit 1.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=helpers.sh
# shellcheck disable=SC1091 # helpers.sh lives beside this script; resolved at runtime
. "$HERE/helpers.sh"

SHOT_TO=${SHOT_TO:-40}
INVERT=${INVERT:-0}
# Screenshots go to a temp dir so parallel runs never clobber each other;
# OUT_SHOT/OUT_CROP override for callers that want a fixed path.
SHOT_DIR=$(mktemp -d)
OUT_SHOT=${OUT_SHOT:-$SHOT_DIR/verdict.png}
OUT_CROP=${OUT_CROP:-$SHOT_DIR/verdict-crop.png}

echo "=== verify-verdict.sh (INVERT=$INVERT) ==="

# --- 1. Preflight -----------------------------------------------------------
step "preflight pids"
APP_PID_BEFORE=$(pgrep -f "$APP_PAT" | head -1)
SRV_PID_BEFORE=$(server_pid)          # listener on the configured port
SRV_NATIVE_BEFORE=$(server_native_pid) # splash serve-native engine pid
[ -n "$APP_PID_BEFORE" ] || { echo "FAIL: app not running"; exit 1; }
[ -n "$SRV_PID_BEFORE" ] || { echo "FAIL: splash server not listening on configured port"; exit 1; }
echo "app pid=$APP_PID_BEFORE server pid=$SRV_PID_BEFORE (native=$SRV_NATIVE_BEFORE)"

step "initial state"
refresh || { echo "FAIL: cannot read tree"; exit 1; }
WIN_ID=$(jqe '.data.focused_element.windowID')
WIN_X=$(jqe '.data.focused_element.frame[0][0]')
WIN_Y=$(jqe '.data.focused_element.frame[0][1]')
WIN_W=$(jqe '.data.focused_element.frame[1][0]')
MAIN_SEL=""; for t_ in $MAIN_TABS; do
  [ "$(sel_of "$t_")" = 1 ] && MAIN_SEL=$t_
done
SUB_SEL=""
if [ "$MAIN_SEL" = Settings ]; then
  for t_ in $SUB_TABS; do [ "$(sel_of "$t_")" = 1 ] && SUB_SEL=$t_; done
fi
echo "initial: main=$MAIN_SEL sub=${SUB_SEL:-none} window=$WIN_ID"

# --- 2. Navigate ------------------------------------------------------------
step "navigate to Settings"
ensure_selected main.tab.settings || { echo "FAIL: navigation"; exit 1; }
step "navigate to Memory"
ensure_selected settings.tab.memory || { echo "FAIL: navigation"; exit 1; }

# --- 3. Locate in tree ------------------------------------------------------
step "locate verdict / context-window elements"
# The verdict box is ONE combined element (settings.memory.verdict): its text
# is the whole "Verdict: …" line, so (a) reads its frame and (c) its text.
BOX_N=$(jqe '[.data.ui_elements[] | select((.identifier // "") == "settings.memory.verdict")] | length')
[ "${BOX_N:-0}" -ge 1 ] || { fail "verdict box (settings.memory.verdict) not in tree"; exit 1; }
read -r BOX_X BOX_Y BOX_W BOX_TEXT <<<"$(jqe '
  [.data.ui_elements[] | select((.identifier // "") == "settings.memory.verdict")] | .[0] |
  "\(.bounds.x) \(.bounds.y) \(.bounds.width) \((.label // "") + " " + (.value // ""))"')"
CTX_Y=$(jqe '[.data.ui_elements[] | select(.ax_role=="AXStaticText" and (.label=="Context Window"))] | .[0].bounds.y // empty')
CARD_X=$(jqe '[.data.ui_elements[] | select(.label=="Memory budget")] | .[0].bounds.x // empty')
CARD_W=$(jqe '[.data.ui_elements[] | select(.label=="Memory budget")] | .[0].bounds.width // empty')
if [ -z "$BOX_Y" ] || [ -z "$CTX_Y" ] || [ -z "$CARD_X" ] || [ -z "$CARD_W" ]; then
  fail "could not locate verdict box / Context Window / Memory budget in tree (box=$BOX_Y ctx=$CTX_Y card=$CARD_X)"
  exit 1
fi
echo "verdict box frame: x=$BOX_X y=$BOX_Y w=$BOX_W · Context Window y=$CTX_Y · text='$BOX_TEXT'"

# --- 4. Assertions ----------------------------------------------------------
step "assertions"
# (a) verdict box above Context Window (INVERT=1 expects below — negative control)
cmp_lt() { awk -v a="$1" -v b="$2" 'BEGIN{exit !(a<b)}'; }
if [ "$INVERT" = 1 ]; then
  if ! cmp_lt "$BOX_Y" "$CTX_Y"; then pass "(a) inverted: verdict below ctx (y $BOX_Y >= $CTX_Y)"; else
    fail "(a) inverted expectation not met: verdict y=$BOX_Y not below ctx y=$CTX_Y"; fi
else
  if cmp_lt "$BOX_Y" "$CTX_Y"; then pass "(a) verdict above Context Window (y $BOX_Y < $CTX_Y)"; else
    fail "(a) verdict NOT above Context Window (y $BOX_Y >= $CTX_Y)"; fi
fi
# (b) full width: the box's left edge and width match the "Memory budget" bar
# element (same card, same content width) within 12 pt each side.
cmp_within() { awk -v a="$1" -v b="$2" 'BEGIN{exit !((a-b)<=12 && (b-a)<=12)}'; }
if cmp_within "$BOX_X" "$CARD_X" && cmp_within "$BOX_W" "$CARD_W"; then
  pass "(b) box spans the card like the Memory budget bar (x $BOX_X vs $CARD_X, w $BOX_W vs $CARD_W)"
else
  fail "(b) box edges off the Memory budget bar (x $BOX_X vs $CARD_X, w $BOX_W vs $CARD_W)"
fi
# (c) verdict word present (the combined box text)
if grep -qE 'fits in RAM|spill|overflow|unknown until first start' <<<"$BOX_TEXT"; then
  pass "(c) verdict text carries verdict word: '$BOX_TEXT'"
else
  fail "(c) no verdict word in box text: '$BOX_TEXT'"
fi

# --- 5. Evidence ------------------------------------------------------------
step "evidence: window shot + verdict-area crop"
if [ "${UI_REAL_CLICKS:-0}" = 1 ]; then
  # In the VM the first capture opens macOS's screen-recording prompt, which
  # covers the app and swallows the clicks of the flows that follow.
  echo "  no shot in the VM"
elif timeout "$SHOT_TO" peekaboo see --mode window --window-id "$WIN_ID" --no-elements \
    --no-remote --path "$OUT_SHOT" --app "$APP" >/dev/null 2>&1 && [ -s "$OUT_SHOT" ]; then
  echo "  window shot: $OUT_SHOT"
else
  echo "  WARN: window shot failed"
fi
# Element crop: peekaboo area mode captures whatever is frontmost on screen and
# refuses app/window targets, so it crops the WRONG window when Splash is
# occluded (observed). Crop from the occlusion-proof window shot with sips instead.
if [ -n "$CARD_X" ] && [ -n "$CARD_W" ] && [ -s "$OUT_SHOT" ]; then
  # The awk output is exactly four numbers, so unquoted word splitting is what
  # `read` needs here (SC2046 is a false positive for this shape).
  # shellcheck disable=SC2046
  read -r RX RY RW RH <<<$(awk -v cx="$CARD_X" -v cy="$BOX_Y" -v cw="$CARD_W" \
    -v wx="$WIN_X" -v wy="$WIN_Y" -v ww="$WIN_W" -v iw="$(sips -g pixelWidth "$OUT_SHOT" | awk '/pixelWidth/{print $2}')" \
    'BEGIN{s=iw/ww; printf "%d %d %d %d", (cx-10-wx)*s, (cy-12-wy)*s, (cw+20)*s, 40*s}')
  [ "$RX" -lt 0 ] && RX=0; [ "$RY" -lt 0 ] && RY=0
  if sips -c "$RH" "$RW" --cropOffset "$RY" "$RX" "$OUT_SHOT" --out "$OUT_CROP" >/dev/null 2>&1 && [ -s "$OUT_CROP" ]; then
    echo "  crop ($RX,$RY,${RW}x${RH} from window shot): $OUT_CROP"
  else
    echo "  WARN: crop failed"
  fi
fi

# --- 6. Restore -------------------------------------------------------------
step "restore initial navigation"
if [ "$MAIN_SEL" = main.tab.settings ] && [ "${SUB_SEL:-settings.tab.memory}" = settings.tab.memory ]; then
  echo "  already at initial state (Settings/Memory)"
elif [ "$MAIN_SEL" = main.tab.settings ]; then
  ensure_selected "${SUB_SEL:-settings.tab.memory}" || echo "  WARN: restore sub-tab unconfirmed"
elif [ -n "$MAIN_SEL" ]; then
  ensure_selected "$MAIN_SEL" || echo "  WARN: restore main tab unconfirmed"
fi

# --- 7. Postflight ----------------------------------------------------------
step "postflight pids"
APP_PID_AFTER=$(pgrep -f "$APP_PAT" | head -1)
SRV_PID_AFTER=$(server_pid)
SRV_NATIVE_AFTER=$(server_native_pid)
if [ "$APP_PID_AFTER" = "$APP_PID_BEFORE" ]; then
  pass "app pid unchanged ($APP_PID_AFTER)"
else
  fail "app pid changed ($APP_PID_BEFORE -> $APP_PID_AFTER)"
fi
if [ "$SRV_PID_AFTER" = "$SRV_PID_BEFORE" ]; then
  pass "server pid unchanged ($SRV_PID_AFTER)"
else
  fail "server pid changed ($SRV_PID_BEFORE -> $SRV_PID_AFTER)"
fi
if [ "$SRV_NATIVE_AFTER" = "$SRV_NATIVE_BEFORE" ]; then
  pass "native pid unchanged ($SRV_NATIVE_AFTER)"
else
  fail "native pid changed ($SRV_NATIVE_BEFORE -> $SRV_NATIVE_AFTER)"
fi

echo "=== result: $NPASS pass, $NFAIL fail, $NSKIP skip in $(el) ==="
[ "$NFAIL" -eq 0 ] && exit 0 || exit 1