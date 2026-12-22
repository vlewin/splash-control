---
name: ui-verify
description: How to load and visually check a UI change in THIS repo (splash-control) without stopping the splash server. Use after any SwiftUI/AppKit change that is visible in the app — rebuild, UI-only reload, screenshot navigation, what may never be clicked, and how to report what was and was not observed.
---

# UI verify

Run `verify-changes` first; this skill starts with a green `make verify`.

## 1. Load the build
1. `make app` (never `make build` alone — `.build/` is not the app).
2. `./Scripts/reload-ui.sh` (= `make reload-ui`): restarts the UI only. It
   prints `ok app <old> -> <new>, server <pid> unchanged`; anything else is a
   failure. Never quit the tray app: that stops the server the agents run on.
3. Proof: `ps -Ao pid,command` shows `dist/Splash.app/Contents/MacOS/SplashControl`;
   the app log shows `restart_ui` → `app_launch` / `adopt_listener`, never
   `stop_listener`.

## 2. Capture
- `make screenshot VIEW=<live|metrics|stats|logs|settings|info> [SUB=<sub-tab>]
  [STATE=lora-menu|model-menu|lora-catalog]`; pair STATE with the tab that
  shows the element. Exit 2 = Accessibility denied, 3 = app not running,
  4 = navigation failed → BLOCKED, never capture the wrong tab.
- Capture before and after; describe the difference against the approved
  mockup (DESIGN.md § 4), spacing in pt (±2).
- A capture proves appearance only. Prove state (field text, config, focus)
  through System Events; no pixel parsing, no coordinate clicks.
- Restore any sub-tab default your navigation changed.
- Reference images: `SnapshotTests.swift` compares SnapView cases with
  `Tests/Snapshots/<case>-<light|dark>.png` (skipped in CI and when
  `Tests/Snapshots/OS_VERSION` differs). A new reusable control gets a case.
- Offscreen view cases: `make snap-view SNAP=<case>` renders one view to PNG
  with no app — use it for states the live app cannot show safely.
- Host-gated UI (RAM tier, display, OS feature) that this Mac does not meet:
  temporarily move the gate so it shows here (e.g. `< 64` → `< 96` GiB,
  marked `// TEMP preview, revert`), `make app` → `make reload-ui` →
  screenshot, then revert, rebuild, reload and `make verify`; prove the revert
  with `git diff HEAD | grep -c 'TEMP preview'` = 0. "Hidden on this host" is
  never a verification result.

## 3. Never
Change user settings, pick menu items that save, click Run, Save, Delete,
Discard, Restart Server, Stop, or start a benchmark. States that need one of
these are reported as `⚠ needs <action>`, not faked.

## 4. Report
Per screenshot: path + what you saw. Then a list of unobserved states with the
reason (⚠). Source-only confirmation is inference, not verification.
