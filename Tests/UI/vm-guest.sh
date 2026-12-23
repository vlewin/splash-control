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
brew tap openclaw/tap >/dev/null 2>&1
brew trust --formula openclaw/tap/peekaboo >/dev/null 2>&1 || true
brew install --quiet coreutils openclaw/tap/peekaboo >/dev/null 2>&1

for model in "$FROM" "$TO"; do
  mkdir -p "$SUPPORT/Splash/models/$model"
  echo '{}' >"$SUPPORT/Splash/models/$model/model.json"
done
mkdir -p "$SUPPORT/SplashControl"
jq -n --arg model "$FROM" --arg splash "$HERE/fake/splash" \
  '{model: $model, splashPath: $splash, port: 8000, autoStart: true}' \
  >"$SUPPORT/SplashControl/splash-control-config.json"

# The first open starts the menu-bar app, the second one opens its window.
open "$HERE/../../dist/Splash.app"
for _ in {1..30}; do
  curl -fs http://127.0.0.1:8000/status 2>/dev/null | jq -e .ready >/dev/null && break
  sleep 1
done
open "$HERE/../../dist/Splash.app"
sleep 2

UI_REAL_CLICKS=1 bash "$HERE/verify-verdict.sh"
UI_REAL_CLICKS=1 bash "$HERE/switch-model.sh" --to "Beta · Q4" --allow-server-restart
UI_REAL_CLICKS=1 bash "$HERE/lifecycle.sh"
