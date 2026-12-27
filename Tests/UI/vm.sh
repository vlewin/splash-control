#!/usr/bin/env bash
# vm.sh — run the model-switch flow in a throwaway macOS VM.
#
# The app is the bundle in dist/, the server is Tests/UI/fake/splash. Nothing
# on this Mac is clicked, and its splash server is never contacted. The VM is
# deleted at the end, also after a failure or Ctrl-C.
#
# Needs Tart (`brew install openai/tools/tart`); the first run downloads the
# base image (about 40 GB). UI_VM_IMAGE and UI_VM_MEMORY (MB) override defaults.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# macOS 27.3, pinned: a moving tag would download 40 GB again on every update.
IMAGE=${UI_VM_IMAGE:-ghcr.io/cirruslabs/macos-golden-gate-base@sha256:c0d35e8553bbf76548ee27eaf7399b87520ce9774c21d1872cfac3c41dee79f6}
export TART_NO_AUTO_PRUNE=1  # tart must not delete other images to make room
MEMORY=${UI_VM_MEMORY:-4096}
VM="splash-control-ui-$$"
LOG=$(mktemp)

command -v tart >/dev/null || { echo "FAIL: tart is not installed"; exit 2; }
[ -d "$ROOT/dist/Splash.app" ] || { echo "FAIL: dist/Splash.app is missing, run make app"; exit 2; }

RUN_PID=""
cleanup() {
  tart stop "$VM" >/dev/null 2>&1 || true
  [ -z "$RUN_PID" ] || wait "$RUN_PID" 2>/dev/null || true
  tart delete "$VM" >/dev/null 2>&1 || true
  rm -f "$LOG"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

echo "--- [0s] start VM"
tart clone "$IMAGE" "$VM"
tart set "$VM" --memory "$MEMORY" --cpu 4
tart run "$VM" --no-graphics >"$LOG" 2>&1 &
RUN_PID=$!
until tart exec "$VM" true >/dev/null 2>&1; do
  kill -0 "$RUN_PID" 2>/dev/null || { echo "FAIL: VM did not start"; cat "$LOG"; exit 2; }
  [ "$SECONDS" -lt 180 ] || { echo "FAIL: VM not reachable after 180s"; exit 2; }
  sleep 2
done

echo "--- [${SECONDS}s] copy the app and the tests"
COPYFILE_DISABLE=1 tar -C "$ROOT" -cf - dist/Splash.app Tests/UI Tests/Fixtures |
  tart exec -i "$VM" bash -c 'mkdir -p ~/sc && tar -C ~/sc -xf -'

echo "--- [${SECONDS}s] prepare and run"
# shellcheck disable=SC2016 # $HOME is the one inside the VM
tart exec "$VM" bash -lc "UI_VM_SCRIPTS='${UI_VM_SCRIPTS:-}' bash \$HOME/sc/Tests/UI/vm-guest.sh"
echo "--- [${SECONDS}s] done"
