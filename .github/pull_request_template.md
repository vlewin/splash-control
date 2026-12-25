## Issue

<!-- Reference the issue this pull request closes, e.g. Fixes #123. -->
Fixes #

## Root cause

<!-- What caused the bug? For a feature, why is it needed? -->

## Change

<!-- What changed and why. -->

## Verification

<!-- Test names, make verify result, make scan result, and what you saw in the running app. Text only; do not commit PNGs. -->

## Release class

<!-- From the conventional commit prefix: fix: patch, feat: minor, ! major, others none. Never edit the version in a PR. -->

## Checklist

- [ ] Branch merged with `origin/main` (behind/ahead count reported)
- [ ] `make verify` green
- [ ] `make scan` green (optional for outside contributors; GitHub runs it too)
- [ ] Touches start, stop, restart, quit or the model picker: yes / no (if yes, the maintainer runs the VM test before merging)
- [ ] `dist/Splash.app` rebuilt and relaunched for UI changes
- [ ] No secrets, personal data or machine paths
