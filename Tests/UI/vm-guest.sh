#!/usr/bin/env bash
# vm-guest.sh — the part of vm.sh that runs inside the VM. It writes a config
# and fake models into the home folder, so it refuses to run on a real Mac.
set -euo pipefail

[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "FAIL: only for a VM"; exit 2; }

HERE="$(cd "$(dirname "$0")" && pwd)"
SUPPORT="$HOME/Library/Application Support"
FROM="test/Alpha-gguf:Q4"
TO="test/Beta-gguf:Q4"

export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
# Peekaboo is pinned: a UI test must not change its own click tool overnight, and
# 4.11.1 answers `dialog list` with ACCESSIBILITY_INCOMPLETE in the guest.
PEEKABOO_VERSION=v4.11.0
PEEKABOO_SHA256=f1229f26f798050ca72ca6c1e39931c1a913e74e564fd90cd454d08d74902546
brew install --quiet coreutils >/dev/null 2>&1
mkdir -p "$HOME/bin"
curl -fsSL -o /tmp/peekaboo.tar.gz \
  "https://github.com/openclaw/Peekaboo/releases/download/$PEEKABOO_VERSION/peekaboo-macos-arm64.tar.gz"
echo "$PEEKABOO_SHA256  /tmp/peekaboo.tar.gz" | shasum -a 256 -c - >/dev/null ||
  { echo "FAIL: peekaboo checksum mismatch" >&2; exit 2; }
mkdir -p /tmp/peekaboo && tar -xzf /tmp/peekaboo.tar.gz -C /tmp/peekaboo
find /tmp/peekaboo -name peekaboo -type f -exec mv {} "$HOME/bin/peekaboo" \;
find /tmp/peekaboo -name 'libswiftCompatibility*.dylib' -exec mv {} "$HOME/bin/" \;
chmod +x "$HOME/bin/peekaboo"
export PATH="$HOME/bin:$PATH"
# The tool drives every click below, so its version belongs in the log.
echo "vm-guest: peekaboo $(peekaboo --version 2>&1 | head -1)" >&2

for model in "$FROM" "$TO"; do
  mkdir -p "$SUPPORT/Splash/models/$model"
  echo '{}' >"$SUPPORT/Splash/models/$model/model.json"
done
mkdir -p "$SUPPORT/SplashControl"
# maxMemory: the load_model memory check compares the configured --max-memory
# against the status fixture's plan floor (39.0 GiB), which the VM's 4 GiB of
# RAM would otherwise fail. The fixture reports a bigger machine than the VM
# is, so the limit sits above that floor instead.
jq -n --arg model "$FROM" --arg splash "$HERE/fake/splash" \
  '{model: $model, splashPath: $splash, port: 8000, autoStart: true, maxMemory: "40G"}' \
  >"$SUPPORT/SplashControl/splash-control-config.json"

# The first open starts the menu-bar app, the second one opens its window.
open "$HERE/../../dist/Splash.app"
for _ in {1..30}; do
  curl -fs http://127.0.0.1:8000/status 2>/dev/null | jq -e .ready >/dev/null && break
  sleep 1
done
open "$HERE/../../dist/Splash.app"
sleep 2

# UI_VM_SCRIPTS picks the scripts to run, so a card that touches the window can
# run only the switch flow instead of the whole test. Empty runs all flows.
wanted=${UI_VM_SCRIPTS:-verify-verdict switch-model ask-button mcp-switch lifecycle}
run_script() { # <script> — one named flow; unknown names stop the run
  case "$1" in
    verify-verdict) UI_REAL_CLICKS=1 bash "$HERE/verify-verdict.sh" ;;
    switch-model) UI_REAL_CLICKS=1 bash "$HERE/switch-model.sh" --to "Beta · Q4" --allow-server-restart ;;
    ask-button) UI_REAL_CLICKS=1 bash "$HERE/ask-button.sh" ;;
    mcp-switch) UI_REAL_CLICKS=1 bash "$HERE/mcp-switch.sh" ;;
    lifecycle) UI_REAL_CLICKS=1 bash "$HERE/lifecycle.sh" ;;
    *) echo "FAIL: unknown UI test '$1'" >&2; exit 2 ;;
  esac
}
# lifecycle quits the app and stops the server, so it always runs last, whatever
# order UI_VM_SCRIPTS names; every other script needs the app still running.
for script in $wanted; do
  [ "$script" = lifecycle ] || run_script "$script"
done
for script in $wanted; do
  [ "$script" = lifecycle ] && run_script lifecycle
done
