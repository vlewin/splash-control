#!/usr/bin/env bash
# dialog-count.sh — checks how one `peekaboo dialog list` answer is read, with no
# VM: the answers recorded from two real runs, plus one answer that saw a dialog.
# Run: bash Tests/UI/dialog-count.sh
set -uo pipefail
cd "$(dirname "$0")" || exit 2
# shellcheck source=helpers.sh
# shellcheck disable=SC1091 # helpers.sh is resolved relative to this script at runtime
source helpers.sh

n=0; bad=0
check() { # <name> <expected count or "unreadable"> <json>
  local name=$1 want=$2 out got rc
  out=$(printf '%s' "$3" | dialog_count_answer); rc=$?
  if [ "$rc" = 0 ]; then got=$out; else got=unreadable; fi
  n=$((n + 1))
  if [ "$got" = "$want" ]; then echo "PASS: $name = $got"
  else echo "FAIL: $name = $got, wanted $want"; bad=$((bad + 1)); fi
}

# Recorded from origin/main, 2026-12-26 20:04: the alert was already gone.
check "alert gone" 0 '{"success":false,"data":null,"error":{"code":"INTERACTION_FAILED","message":"No dialog matched the selected target.","hint":"Candidate window IDs: none."}}'
# Recorded from this branch, 2026-12-26 19:55: the hierarchy could not be read.
check "unreadable hierarchy" unreadable '{"success":false,"data":null,"error":{"code":"ACCESSIBILITY_INCOMPLETE","message":"Dialog hierarchy classification or children could not be read completely."}}'
# A successful answer that saw the alert.
check "dialog open" 1 '{"success":true,"data":{"subrole":"AXDialog","title":"Replace the running model?"}}'
# A successful answer with no alert in it.
check "no alert, read fine" 0 '{"success":true,"data":null}'
# Any other failure stays unreadable: it must never count as zero.
check "other error" unreadable '{"success":false,"error":{"code":"TIMEOUT","message":"took too long"}}'

[ "$bad" = 0 ] || exit 1
echo "$n checks passed"
