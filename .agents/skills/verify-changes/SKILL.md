---
name: verify-changes
description: How to check Swift/script changes in THIS repo (splash-control) before reporting or committing. Use for every code change, by delegates and the orchestrator alike — the fast per-edit loop, the one full gate at the end, what to report, and when to stop as BLOCKED.
---

# Verify changes

Quality comes from one full `make verify` on the finished tree; speed comes
from never running it more than once per tree.

## 1. Per edit (seconds, not minutes)
- Save the file first.
- `make quick TESTS=<suite>`: incremental build, the matching tests only,
  `swift-format lint --strict` on changed `Sources/` files. `<suite>` is the
  test struct/file stem you touched (`PendingRestart`, `LoRAAdapters`, …).
- Format only files you changed: `xcrun swift-format format --in-place <file>`.
  Never `make fmt` repo-wide; revert formatter reflow in files you did not edit.
- New behaviour gets a test in the same edit. Option lists: three states
  (none, selected-in-list, selected-not-in-list). Pull logic out of views
  into pure functions to test it; never a test that restates the expression.

## 1b. Read failures from the log, never from another run
- Every gate writes its full output once: `make verify > .build/verify.log 2>&1`
  (same for `make test`). Read failures with `grep -n -A20 'recorded an issue\|error:' .build/verify.log`.
- After a red result rerun only the failing suite (`make quick TESTS=<name>`),
  then `make verify` once more at the end. Never re-run a full gate just to
  grep its output differently: long tool output also slows every later step.
- Colours, spacing or layout changed → the reference images in
  `Tests/Snapshots/` fail by design: `SNAPSHOT_RECORD=1 make quick TESTS=Snapshot`
  once, open the new PNGs and the diffs in `/tmp/snapshots/`, report them.

## 2. Once, at the end
- `make verify` (check + test + lint) — never separate build/check/test/lint
  runs; verify covers them. Run it in the foreground.
- Report the tree it ran on: `git diff HEAD | shasum` plus the two
  `Test run with N tests` lines.
- `make app` only when the bundle must change; UI-visible changes continue
  with the `ui-verify` skill.

## 3. Orchestrator
- Reported hash == `git diff HEAD | shasum` now → the delegate's verify covers
  the tree; do not re-run. Any later edit (yours too) → one more `make verify`.
- Read the whole diff before committing; plausibility is not correctness.

## 4. One builder per checkout
Only one agent (orchestrator included) edits Swift or runs `make` in a shared
checkout: every build compiles all files. Parallel Swift work uses a worktree.

## 5. BLOCKED
Stop at once and end with `BLOCKED: <cause> · <evidence> · <what you need>`
when: a build/test fails in files you do not own, a permission or tool is
missing, the same gate fails twice, or the task is ambiguous. Never wait, poll,
retry in the background, or edit files you do not own to get around it.

## 6. Before a PR (orchestrator)
`make pre-pr` (fmt → verify → scan); `make scan` must be green before a PR is
opened or marked ready.

- `make scan` runs `semgrep`, `qlty check --all`, `shellcheck Scripts/*.sh` and
  `gitleaks` over history and tree (~1 min; install `semgrep qlty gitleaks`).
  CI runs the same script. A finding is new drift: fix it or suppress that line
  with a reason (`# nosemgrep`), never by widening config or deleting a plugin.
- The semgrep rules are fetched at the commit pinned in `Scripts/scan.sh` (their
  license forbids vendoring). To upgrade: `make scan-rules`, review the diff,
  move `RULES_COMMIT`, commit.
