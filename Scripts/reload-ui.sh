#!/usr/bin/env bash
# Load a rebuilt dist/Splash.app without stopping the splash server: clicks
# Developer Tools → Restart Splash Control, then proves the app pid changed and
# the server pid did not. Prints one line; exits 1 on any mismatch.
set -euo pipefail
app_pid() { pgrep -f 'dist/Splash.app/Contents/MacOS/SplashControl' | head -1 || true; }
srv_pid() { pgrep -f 'splash serve' | head -1 || true; }
a0=$(app_pid)
s0=$(srv_pid)
[ -n "$a0" ] || { echo "reload-ui: FAIL app not running"; exit 1; }
if ! timeout 30 osascript -e 'tell application "System Events" to tell process "SplashControl"' \
  -e 'click menu bar item 1 of menu bar 2' -e 'delay 0.5' \
  -e 'click menu item "Restart Splash Control" of menu 1 of menu bar item 1 of menu bar 2' \
  -e 'end tell' >/dev/null; then
  echo "reload-ui: FAIL menu click (Accessibility?)"
  exit 1
fi
a1=""
for _ in $(seq 1 40); do
  a1=$(app_pid)
  [ -n "$a1" ] && [ "$a1" != "$a0" ] && break
  sleep 0.5
done
s1=$(srv_pid)
if [ -z "$a1" ] || [ "$a1" = "$a0" ]; then echo "reload-ui: FAIL app pid unchanged ($a0)"; exit 1; fi
if [ "$s1" != "$s0" ]; then echo "reload-ui: FAIL server pid changed $s0 -> $s1"; exit 1; fi
sleep 3 # let the new instance finish launching so a following screenshot finds it
echo "reload-ui: ok app $a0 -> $a1, server $s0 unchanged"
