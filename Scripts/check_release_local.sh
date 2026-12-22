#!/usr/bin/env bash
# Guards of Scripts/release-local.sh, exercised in a throwaway repo with stubbed
# gh / git-push / make, so nothing real is ever published.
#   ./Scripts/check_release_local.sh
# The stubs log every argv to one call log, so a case can assert what was called
# (and, for the dry run, what was NOT).
set -euo pipefail
cd "$(dirname "$0")/.."
REAL_GIT="$(command -v git)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

bin="$work/bin"; repo="$work/repo"; origin="$work/origin.git"
log="$work/calls.log"; scen="$work/scenario"; out="$work/out.txt"

# --- stubs -------------------------------------------------------------------
mkdir -p "$bin"
# gh: emits the scalars release-local.sh reads through --jq.
cat >"$bin/gh" <<'STUB'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$CALL_LOG"
. "$SCENARIO_FILE"
case " $* " in
  *" auth status "*) exit "${AUTH_FAIL:-0}";;
  *" repo view "*) echo "vlewin/splash-control"; exit 0;;
  *" run list "*release-rerun.yml*) echo "${RERUN_PENDING:-0}"; exit 0;;
  *" run list "*)
    if [ "${RUN_COUNT:-1}" = 0 ]; then echo ""; exit 0; fi
    echo "${RUN_LINE:-1|completed|failure}"; exit 0;;
  */actions/runs/*jobs*) echo "${RUN_STEPS:-0}"; exit 0;;
  *" release view "*) exit "${RELEASE_VIEW:-1}";;
  *" release download "*)
    dest=""; prev=""
    for a in "$@"; do [ "$prev" = "--dir" ] && dest="$a"; prev="$a"; done
    mkdir -p "$dest"; cp dist/SplashControl-*.zip dist/*.sha256 "$dest/"; exit 0;;
esac
exit 0
STUB
# git: logs every call; only the tap clone and a tap-URL push are faked, so the
# test repo's own origin push stays real (and local).
cat >"$bin/git" <<STUB
#!/usr/bin/env bash
printf 'git %s\n' "\$*" >>"\$CALL_LOG"
for a in "\$@"; do case "\$a" in *github.com/vlewin/tap*) tap="\$a";; esac; done
if [ -n "\${tap:-}" ]; then
  case "\${1:-}" in
    clone) dest="\${@: -1}"; mkdir -p "\$dest"; touch "\$dest/.fake-tap"
      "$REAL_GIT" init -q "\$dest"
      "$REAL_GIT" -C "\$dest" config user.email test.local
      "$REAL_GIT" -C "\$dest" config user.name Test
      exit 0;;
  esac
fi
# A push inside a faked tap clone is faked too: the tap is never real here.
dir="."; prev=""; pushed=""
for a in "\$@"; do
  [ "\$a" = push ] && pushed=1
  [ "\$prev" = -C ] && dir="\$a"
  prev="\$a"
done
if [ -n "\$pushed" ] && [ -f "\$dir/.fake-tap" ]; then exit 0; fi
exec "$REAL_GIT" "\$@"
STUB
cat >"$bin/codesign" <<'STUB'
#!/usr/bin/env bash
printf 'codesign %s\n' "$*" >>"$CALL_LOG"
exit 0
STUB
# defaults read <plist> CFBundleShortVersionString: answers what make-app stamped.
cat >"$bin/defaults" <<'STUB'
#!/usr/bin/env bash
printf 'defaults %s\n' "$*" >>"$CALL_LOG"
[ "${1:-}" = read ] && sed -n 's/^STAMP://p' "$2"
exit 0
STUB
cat >"$bin/make" <<'STUB'
#!/usr/bin/env bash
printf 'make %s\n' "$*" >>"$CALL_LOG"
exit "${MAKE_STATUS:-0}"
STUB
chmod +x "$bin"/*

# --- temp repo ---------------------------------------------------------------
# The scripts resolve their repo root from $0, so they are copied in; make-app.sh
# and render-cask.sh are replaced by fakes (not under test here).
mkrepo() {
  rm -rf "$repo" "$origin"; mkdir -p "$repo/Scripts"
  "$REAL_GIT" init -q --bare "$origin"
  "$REAL_GIT" -C "$repo" init -q -b main
  "$REAL_GIT" -C "$repo" config user.email test.local
  "$REAL_GIT" -C "$repo" config user.name Test
  cp Scripts/release-local.sh Scripts/release-publish.sh "$repo/Scripts/"
  cat >"$repo/Scripts/make-app.sh" <<'FAKE'
#!/usr/bin/env bash
version="${1#v}"
mkdir -p dist/Splash.app/Contents
printf 'STAMP:%s\n' "$version" >dist/Splash.app/Contents/Info.plist
FAKE
  cat >"$repo/Scripts/render-cask.sh" <<'FAKE'
#!/usr/bin/env bash
printf 'render-cask %s\n' "$*" >>"$CALL_LOG"
printf 'cask stub %s\n' "$1" >"dist/SplashControl-${1}.cask"
FAKE
  echo seed >"$repo/README.md"
  "$REAL_GIT" -C "$repo" add -A
  "$REAL_GIT" -C "$repo" commit -qm "fix: seed"
  "$REAL_GIT" -C "$repo" tag v1.0.0
  "$REAL_GIT" -C "$repo" remote add origin "$origin"
  "$REAL_GIT" -C "$repo" push -q origin HEAD:refs/heads/main --tags
}
# Push a newer commit to origin, leaving the repo behind it.
advance_origin() {
  local tmp="$work/advance"
  rm -rf "$tmp"; "$REAL_GIT" clone -q --branch main "$origin" "$tmp"
  "$REAL_GIT" -C "$tmp" config user.email test.local
  "$REAL_GIT" -C "$tmp" config user.name Test
  echo more >"$tmp/EXTRA.md"
  "$REAL_GIT" -C "$tmp" add -A
  "$REAL_GIT" -C "$tmp" commit -qm "feat: extra"
  "$REAL_GIT" -C "$tmp" push -q origin main
}

# --- case runner -------------------------------------------------------------
: >"$scen"; : >"$log"
confirm=""
run_local() {
  : >"$log"; status=0
  ( cd "$repo" && PATH="$bin:$PATH" SCENARIO_FILE="$scen" CALL_LOG="$log" \
      CONFIRM="$confirm" bash Scripts/release-local.sh ) >"$out" 2>&1 || status=$?
}
# invoked by name through check_case
# shellcheck disable=SC2329
called() { grep -qF "$1" "$log"; }
# invoked by name through check_case
# shellcheck disable=SC2329
refuse() { # name, message fragment
  if [ "$status" -eq 0 ]; then echo "FAIL $1: expected a refusal"; cat "$out"; return 1; fi
  if ! grep -qF "$2" "$out"; then echo "FAIL $1: no '$2' in output"; cat "$out"; return 1; fi
  echo "ok   $1"
}
pass() { echo "ok   $1"; }
# invoked by name through check_case
# shellcheck disable=SC2329
expect_ok() { # name, expected fragment in a successful run
  if [ "$status" -ne 0 ]; then echo "FAIL $1: exit $status"; cat "$out"; return 1; fi
  grep -qF "$2" "$out" || { echo "FAIL $1: no '$2' in output"; cat "$out"; return 1; }
  echo "ok   $1"
}
# invoked by name through check_case
# shellcheck disable=SC2329
# fragment that must be absent from the call log
not_called() {
  if grep -qF "$1" "$log"; then echo "FAIL: called '$1'"; return 1; fi
}
commit_as() {
  echo "$1" >>"$repo/NOTE.md"
  "$REAL_GIT" -C "$repo" add -A
  "$REAL_GIT" -C "$repo" commit -qm "$1"
  "$REAL_GIT" -C "$repo" push -q origin main
}
failures=0
check_case() { if "$@"; then :; else failures=$((failures + 1)); fi; }

# --- guard (a): environment --------------------------------------------------
scenario() { printf '%q\n' "$@" >"$scen"; }

mkrepo; scenario "AUTH_FAIL=1"; run_local
check_case refuse "gh not signed in" "not signed in"

mkrepo; scenario "RUN_COUNT=0"; echo dirt >>"$repo/README.md"; run_local
check_case refuse "dirty tree" "not clean"

mkrepo; advance_origin; scenario "RUN_COUNT=0"; run_local
check_case refuse "behind origin/main" "origin/main"

# --- guard (b): the exception ------------------------------------------------
mkrepo; scenario "RUN_COUNT=0"; run_local
check_case refuse "no release run" "no Release run"

mkrepo; scenario "RUN_LINE=1|queued|"; run_local
check_case refuse "run queued" "queued"

mkrepo; scenario "RUN_LINE=1|completed|success"; run_local
check_case refuse "run succeeded" "succeeded"

mkrepo; scenario "RUN_LINE=1|completed|failure" "RUN_STEPS=12"; run_local
check_case refuse "failed with steps run" "12 steps"

mkrepo; scenario "RERUN_PENDING=1"; run_local
check_case refuse "rerun in progress" "rerun"

# --- (c) version from Conventional Commits -----------------------------------
mkrepo; scenario "RUN_STEPS=0"; commit_as "feat: new panel"; confirm=""; run_local
check_case expect_ok "feat -> minor" "v1.1.0"

mkrepo; scenario "RUN_STEPS=0"; commit_as "fix: crash"; confirm=""; run_local
check_case expect_ok "fix -> patch" "v1.0.1"

mkrepo; scenario "RUN_STEPS=0"; commit_as "feat!: drop the old flag"; confirm=""; run_local
check_case expect_ok "feat! -> major" "v2.0.0"
check_case expect_ok "breaking change is in the notes" "* drop the old flag (["

mkrepo; scenario "RUN_STEPS=0"; commit_as "chore: tidy"; confirm=""; run_local
check_case refuse "chore only refuses" "nothing to release"

# --- (g) dry run and the CONFIRM gate ----------------------------------------
mkrepo; scenario "RUN_STEPS=0"; commit_as "feat: new panel"; confirm="v9.9.9"; run_local
check_case refuse "wrong CONFIRM" "is not the computed tag"
check_case not_called "make verify"

mkrepo; scenario "RUN_STEPS=0"; commit_as "feat: new panel"; confirm=""; run_local
check_case expect_ok "dry run says nothing published" "Nothing published"
check_case expect_ok "notes drop the type prefix" "* new panel (["
check_case not_called "gh release create"
check_case not_called "gh release upload"
check_case not_called "gh release edit"
check_case not_called "push -q"
check_case not_called "vlewin/tap"

# --- (h) the publish order ---------------------------------------------------
mkrepo; scenario "RUN_STEPS=0"; commit_as "feat: new panel"; confirm="v1.1.0"; run_local
# invoked by name through check_case
# shellcheck disable=SC2329
check_order() {
  if [ "$status" -ne 0 ]; then echo "FAIL publish order: exit $status"; cat "$out"; return 1; fi
  seq=$(grep -oE 'make verify|release create|release upload|release download|release edit|render-cask|push -q origin' "$log" | tr '\n' ' ')
  want="make verify release create release upload release download release edit render-cask push -q origin "
  if [ "$seq" != "$want" ]; then echo "FAIL publish order: $seq"; cat "$out"; cat "$log"; return 1; fi
  [ ! -e "$repo/verify-assets" ] || { echo "FAIL publish order: verify-assets left behind"; return 1; }
  pass "publish order"
}
check_case check_order

# --- the jq expressions the guards read ---------------------------------------
echo '[{"databaseId":7,"status":"completed","conclusion":"failure"}]' \
  | jq -e 'if length == 0 then "" else "\(.[0].databaseId)|\(.[0].status)|\(.[0].conclusion)" end' >/dev/null
echo '[{"status":"queued"},{"status":"completed"}]' \
  | jq -e '[.[] | select(.status == "queued" or .status == "in_progress")] | length' >/dev/null
pass "jq: guard expressions parse"

[ "$failures" -eq 0 ] && echo "all checks passed" || echo "$failures FAILED"
exit "$((failures == 0 ? 0 : 1))"
