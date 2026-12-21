#!/usr/bin/env bash
# Gate for UI automation: prove this shell may drive SplashControl through
# System Events before a capture navigates the app. screenshot.sh runs it
# whenever SUB/STATE needs System Events; `make ax-check` runs it directly.
# Exit: 0 ok · 2 Accessibility denied · 3 app not running.
set -uo pipefail

if ! pgrep -x SplashControl >/dev/null 2>&1; then
  echo "ax-check: app not running" >&2
  exit 3
fi

if osascript -e 'tell application "System Events" to tell process "SplashControl" to get name of every window' >/dev/null 2>&1; then
  echo "ax-check: ok"
  exit 0
fi

# Name the app that holds the Accessibility grant: walk the process tree up
# from this shell to the first process inside a .app bundle.
parent="this terminal"
pid=$$
for _ in 1 2 3 4 5 6 7 8; do
  ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d '[:space:]')
  case "$ppid" in ''|0|1) break ;; esac
  comm=$(ps -o comm= -p "$ppid" 2>/dev/null)
  case "$comm" in
    *.app/*) parent=$(basename "${comm%%.app/*}"); break ;;
  esac
  pid=$ppid
done

echo "ax-check: Accessibility denied for $parent → System Settings → Privacy & Security → Accessibility → enable it, then rerun" >&2
exit 2