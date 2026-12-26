#!/usr/bin/env bash
# ask-button.sh — the Ask toolbar button opens and closes the panel with a real
# mouse click at its centre. An accessibility press would skip the button's own
# hit test, which is the part a toolbar change can break.
set -uo pipefail
# shellcheck source=Tests/UI/helpers.sh
source "$(dirname "$0")/helpers.sh"

# The "main.ask" element as one compact JSON line, or nothing.
ask_el() { jqe -c '[.data.ui_elements[] | select(.identifier? == "main.ask")] | .[0] // empty'; }

# Centre of "main.ask" in screen coordinates ("x,y"), or nothing when the tree
# carries no bounds for the element at all.
ask_centre() {
  ask_el | jq -r '
    if . == null then empty
    else ((.frame // .bounds // .data // .) | .rect? // .) as $r
      | ($r.x? // $r.origin?.x? // .x?) as $x
      | ($r.y? // $r.origin?.y? // .y?) as $y
      | ($r.width?  // $r.size?.width?  // .width?)  as $w
      | ($r.height? // $r.size?.height? // .height?) as $h
      | if $x and $y and $w and $h then "\($x + $w / 2),\($y + $h / 2)" else empty end
    end'
}

click_ask() { # <centre>
  timeout "$STEP_TO" peekaboo click --at "$1" --foreground --no-remote >/dev/null 2>&1
}

refresh || { fail "tree read"; exit 1; }
has_id main.ask || { fail "the Ask button is not in the toolbar"; exit 1; }

for step in 1 2; do
  # The centre must come from the tree of this step: the window grows when the
  # panel opens, so main.ask moves between clicks.
  refresh || { fail "tree read for click $step"; exit 1; }
  centre=$(ask_centre)
  [ -n "$centre" ] || {
    echo "  main.ask as returned:"
    ask_el | sed 's/^/    /'
    fail "no bounds for main.ask"; exit 1; }
  echo "click at $centre"
  click_ask "$centre"
  sleep 2
  refresh || { fail "tree read after click $step"; exit 1; }
  if [ "$step" = 1 ]; then
    if has_id ask.close; then pass "a click at the centre opens the panel"
    else fail "a click at the centre did not open the panel"; fi
  else
    if has_id ask.close; then fail "a second click did not close the panel"
    else pass "a second click closes the panel"; fi
  fi
done