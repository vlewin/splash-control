# AGENTS.md

The working contract for humans and AI agents changing this repository. Read it
in full before writing code; it is the only file you must read *at session start*, and § 13 names the reference doc for runtime, UI, or screenshot work.
Local override: session start requires this file plus §13-gated ARCHITECTURE.md/DESIGN.md reads; "only file" means only AGENTS.md, not only source.

If a task prompt conflicts with this file, **stop and report the conflict**
before proceeding. Do not silently pick a side.

**Working code only. Finish the job. Plausibility is not correctness.**

## 0. Non-negotiables
These rules override everything else in this file when in conflict:

1. **No flattery, no filler.** Skip openers like "Great question", "You're absolutely right", "Excellent idea", "I'd be happy to". Start with the answer or the action.
2. **Disagree when you disagree.** If the user's premise is wrong, say so before doing the work. Agreeing with false premises to be polite is the single worst failure mode in coding agents.
3. **Never fabricate.** Not file paths, not commit hashes, not API names, not test results, not library functions. If you don't know, read the file, run the command, or say "I don't know, let me check."
4. **Stop when confused.** If the task has two plausible interpretations, resolve it by reading the code or asking (§ 8) — never pick silently and proceed.
5. **Touch only what you must.** Every changed line must trace directly to the user's request. No drive-by refactors, reformatting, or "while I was in there" cleanups.

## 1. Before writing code
**Goal: understand the problem and the codebase before producing a diff.**

- State the plan before editing; non-trivial work gets numbered steps with a verification check each.
- Read touched files and their callers; use `rg`/subagents (§5.1) to keep context clean.
- Match existing patterns even when you'd do it differently greenfield.
- Surface assumptions out loud; do not bury them in the implementation.
- Present tradeoffs for competing approaches; trivial one-line diffs are exempt.

## 2. Writing code: simplicity first
**Goal: the minimum code that solves the stated problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code. No configurability, flexibility, or hooks that were not requested.
- No error handling for impossible scenarios. Handle the failures that can actually happen.
- If the solution runs 200 lines and could be 50, rewrite it before showing it.
- If you add "for future extensibility", stop — that is a future decision.
- Bias toward deleting code over adding code. Shipping less is almost always better.
- The test: would a senior engineer reading the diff call this overcomplicated? If yes, simplify.

## 3. Surgical changes
**Goal: clean, reviewable diffs. Change only what the request requires.**

- Do not "improve" adjacent code, comments, formatting, or imports that are not part of the task.
- Do not refactor code that works just because you are in the file.
- Do not delete pre-existing dead code unless asked. If you notice it, mention it in the summary.
- Do clean up orphans created by your own changes (unused imports, variables, functions your edit made obsolete).
- Match the project's existing style exactly: indentation, quotes, naming, file layout.
- The test: every changed line traces directly to the user's request. If a line fails that test, revert it.

## 4. Goal-driven execution
**Goal: define success as something you can verify, then loop until verified.**

Rewrite vague asks as verifiable goals: invalid-input tests for "validation"; a failing repro for "fix the bug"; before/after suite + no API change for "refactor"; a benchmark showing improvement for "faster".

For every task:
1. State the success criteria before writing code.
2. Write the verification (test, script, benchmark, screenshot diff) where practical.
3. Run the verification. Read the output. Do not claim success without checking.
4. If the verification fails, fix the cause, not the test — within §6's stop bound (two failed corrections, then stop and report).

## 5. Tool use and verification

### 5.1 Codebase discovery
Discover symbols/call sites with raw `rg` + targeted reads, or a read-only `research` subagent.

### 5.2 Rust Token Killer (`rtk`)
Optional for noisy read-only listings. Run `rg`/`gh`/`brew`/file listings directly
for existence checks and small listings (`rtk` hides empty searches), and run
`make`/`swift test`/`git`/diagnostics directly so error and warning counts stay verbatim (§ 5.3).

### 5.3 Verification principles
- Prefer running the code to guessing about the code. If a test suite exists, run it. If a linter exists, run it.
- Never report "done" based on a plausible-looking diff alone. **Plausibility is not correctness.**
- When debugging, address root causes, not symptoms. Suppressing the error is not fixing the error.
- For UI changes, verify visually: screenshot before, screenshot after, describe the diff. Rebuild `dist/Splash.app`, trigger **Restart Splash Control** to load it (§ 11), then capture. If Accessibility blocks the unattended menu click, ask the user to click it and report visual verification as ⚠️ until it is observed.
- When reading logs, errors, or stack traces, read the whole thing. Half-read traces produce wrong fixes. Explain every error or warning from tool output in the report or under Open questions — never drop one silently.

## 6. Session hygiene
- Context is the constraint: long sessions with failed attempts perform worse than fresh ones. **After two failed corrections on the same issue, stop** — summarize what you learned and ask the user to reset the session with a sharper prompt.

## 7. Communication style
- **Direct, not diplomatic.** "This won't scale because X" beats "That's an interesting approach, but have you considered...".
- **Concise by default.** Two or three short paragraphs unless the user asks for depth. No padding, no restating the question, no ceremonial closings.
- When a question has a clear answer, give it. When it does not, say so and give your best read on the tradeoffs.
- Celebrate only what matters: shipping, solving genuinely hard problems, metrics that moved. Not feature ideas, not scope creep.
- No excessive bullet points, no unprompted headers, no emoji. Prose is usually clearer than structure for short answers.

## 8. When to ask, when to proceed
**Ask before proceeding when:**
- The request has two plausible interpretations and the choice materially affects the output.
- The change touches something you've been told is load-bearing, versioned, or has a migration path.
- You need a credential, a secret, or a production resource you don't have access to.
- The user's stated goal and the literal request appear to conflict.

**Proceed without asking when:**
- The task is trivial and reversible (typo, rename a local variable, add a log line).
- The ambiguity can be resolved by reading the code or running a command.
- The user has already answered the question once in this session.

## 9. Project Learnings & Self-improvement loop
Record corrections here as one-line rules ("Always use X for Y"), not vague advice; tighten an existing rule instead of duplicating it.

- *Learnings log*:
  - Never commit or push without explicit user approval — stage, show the diff and proposed message, wait for confirmation.
  - Never start a shell-command line with `=` (`===` separators) — zsh expands a leading `=` to a command path; use `---` instead.
  - Never evaluate O(N) bucketing or geometry inside Chart/ForEach mark closures — hoist once before the builder.
  - Never run an interactive git command (`rebase --continue`, `commit`, `rebase -i`) in the background: with no TTY it blocks forever on the editor. Run it in the foreground with `GIT_EDITOR=true`.
  - Never stop the `splash` server — the agent runs on it. UI tests that open menus or restart it need a yes first (Tests/UI/README.md). Load a rebuilt UI via **Restart Splash Control** (Developer Tools): it sets `keepServerOnQuit`, so the app pid changes, the splash pid does not. If the running copy predates it, announce a restart and choose **Keep Running**.
  - Always test pickers/option lists in three states (none, selected-in-list, selected-not-in-list) — `where x != selected` dropped the selection twice.
  - Always `git fetch` and merge `origin/main` into the PR branch immediately before creating a PR, and report the behind/ahead count so the base is checkable, not assumed.
- *Rotation*: ≤ 10 entries; fold durable rules into their section; periodically delete lines whose removal causes no mistake.
- *Size budget*: ≤ ~320 lines / ≤ 20 KB (Codex truncates at 32 KiB). New detail goes to a reference doc.

## 10. Project context & Invariant constraints

### System boundary
Splash Control is a macOS menu-bar app that starts/monitors/controls a local
`splash` server (`GET /status` on 127.0.0.1) and renders seven tabs (Live,
Metrics, Statistics, Logs, Clients, Settings, Info). **No backend of our own:**
the runtime lives in `incoai/splash` — never edit it here. Tag upstream findings.

### Locked stack
- **Language**: Swift 5.10; `SplashControl` app + `SplashControlKit` logic library.
  **New logic goes into the kit** (Foundation only, PR-tested on Linux);
  the app holds only UI and macOS integration.
- **Platform floor**: `Package.swift` declares `.macOS("26.4")`, mirroring the
  runtime's Apple M3+ / macOS 26.4+ floor; keep Info.plist's
  `LSMinimumSystemVersion` in sync.
- **UI**: SwiftUI + AppKit menu bar (`TrayController`). **Zero external SPM
  dependencies** — adding one needs tradeoff analysis + explicit approval (§15).
- **Build**: `make build` / `verify` / `app` / `check` / `test`; targets delegate
  to `Scripts/`, the Makefile holds no logic.

### Core invariants & house rules
- `StatusDTO` is a **mirror of the server schema**, not our domain model. Conversions happen in `StatsModel`/views.
- One concern per file. If a view file grows past ~600 lines of new UI, split it.
- Never commit `.build/`, `dist/`, `*.log`, or `issues/` (all gitignored).
- **Reference documentation must stay environment-agnostic.** No absolute home paths, machine names, local usernames, or "the user's Mac". Write `~/…` or a repo-relative path.
- **Don't commit the injected `server.py`** (throwaway local instrumentation inside Homebrew Cellar).
- Incidental cleanups must be minimal, in-task, and explicitly listed with file paths in the report.

### Task state
No transient checklist file is kept in this repo. Session state lives in git history; the per-task report goes to chat in §14 format.

## 11. Verifying your work

Kit and app logic are covered by Swift Testing (`make test`; PRs run only the kit tests, on Linux). CLT lacks `Testing`, so the Makefile defaults to Homebrew Swift (`SWIFT_TOOLCHAIN=…` overrides). The **rendering layer** has no runner (no `xctest`; XCUITest breaks zero-SPM-deps); it is defended by construction plus static lints.

### Checks

```bash
make quick    # inner loop per edit: build + TESTS=<suite> + lint changed files
make check    # script suites (core + agent-status)
make test     # swift-testing suites (kit + app)
make lint     # formatter gate (strict, zero warnings)
make fmt      # rewrite Sources with that same formatter
make verify   # all hard gates: check + test + lint, every one green
make scan     # security scan: semgrep + qlty + shellcheck + gitleaks (history and tree)
make scan-rules # show rule changes since the pinned semgrep-rules commit
make pre-pr   # fmt, then verify, then scan — the PR gate in one command
make app      # assemble dist/Splash.app
```

`make pre-pr` = `fmt` then `verify` then `scan` (fmt rewrites what lint checks).
`make scan` is **mandatory before a PR** and before marking one ready: it runs `semgrep`, `qlty check --all`,
`shellcheck Scripts/*.sh` and `gitleaks` over history and tree; CI runs the same
script with pinned versions. Locally install
`semgrep qlty gitleaks` (qlty reads committed `.qlty/qlty.toml`); ~1 min. A
finding is new drift: fix it or suppress that line with a reason
(`# nosemgrep`), never by widening config or deleting a plugin.

The semgrep ruleset is not vendored (license forbids redistribution):
`Scripts/scan.sh` fetches `semgrep/semgrep-rules` at the commit pinned at its
top, so rules never drift. To upgrade: `make scan-rules`, review the diff,
move `RULES_COMMIT`, commit. `make lint` must be clean (DTOs use explicit `CodingKeys` for
snake_case, so the formatter never fights the wire schema). Check scripts
compile with `swiftc`; fixtures live in `Tests/Fixtures/`.

### `dist/Splash.app` is the app; `.build/` is not

`swift build` writes `.build/`; only `Scripts/make-app.sh` produces `dist/Splash.app`. After behaviour/UI/Settings changes run `make app`; only UI-visible changes need relaunch+inspect (§ 9: use the UI-only restart, never quit the tray). Logic changes need gates only.

Steps (rebuild, `reload-ui`, pid proof, capture): the `ui-verify` skill. Report done with the bundle path.

### Screenshots

```bash
make screenshot VIEW=settings   # live|metrics|stats|logs|settings|info (default: live); THEME=light|dark
```

Window-targeted; inspect the PNG. A capture settles **appearance** only
(layout, clipping, spacing); prove **state** (field text, config file, key
routing) through System Events against the live bundle. No pixel parsing or
coordinate clicks — see [DESIGN.md](DESIGN.md) § 4.

`SUB=`/`STATE=` navigation runs `Scripts/ax-check.sh` first (`make ax-check` is
the same gate; 0 ok · 2 Accessibility denied · 3 app not running) and exits 4
on a failed navigation, so a denied grant never captures the wrong tab.
`STATE=lora-menu|model-menu|lora-catalog` opens the named state by element
name/role only, captures the menu/sheet's own window, then presses Escape; pair
it with the tab showing the element (e.g. `VIEW=settings`); the catalog
sheet's Close button is the fallback.

### Layout safety rules

Read [DESIGN.md](DESIGN.md) before touching any SwiftUI view (which sections: § 13). If code disagrees with it, fix the code.

`check_core.sh` carries static `lint:` greps that pin these shapes. They run in milliseconds; run them.

Local override: task is not complete until make verify green, dist/Splash.app rebuilt (+ relaunched for UI-visible changes), changes committed on a feature branch with explicit approval (§9); §14 8-section report shape binds.

### Commit on completion

A task is not complete until `make verify` is green, `make-app.sh` assembled the
bundle, the app was relaunched and inspected for UI changes, and every
implementation file is committed.

### Commit format and versioning

- Commit messages: subject under 72 chars, conventional prefix (`feat:`, `fix:`,
  `docs:`, `refactor:`, `chore:`, `style:`, `test:`), body explains the why.
  One concern per commit.

### The version comes from the tag, never from a PR
- `CFBundleShortVersionString` is **not stored**: `Resources/Info.plist` has
  `0.0.0-dev`; `Scripts/make-app.sh` stamps CI's minted tag or local
  `git describe --tags --always`. Never edit a version in a PR or add a bump
  commit. `release.yml` mints the tag from conventional prefixes (`fix:` patch,
  `feat:` minor, `!` major; anything else mints nothing). `make release-local`
  is only for a run that got no macOS runner, and publishing needs approval.
- `CFBundleVersion` is stamped too; Info.plist changes only for non-version keys
  (e.g. `LSMinimumSystemVersion`).

## 12. Sources of truth

Local override: sources-of-truth ranking (§12 1–5) outranks global tool defaults for schema/behavior facts; live server probe wins.

In priority order. Flag contradictions; do not copy them forward.

1. **This file & [ARCHITECTURE.md](ARCHITECTURE.md)** — process, conventions, runtime contract.
2. **[DESIGN.md](DESIGN.md)** — tokens, colors, typography, alignment.
3. **Live server** — probe `curl -s http://127.0.0.1:8000/status`; outranks any doc
   on schema/behaviour (docs go stale, the server does not).
4. **`incoai/splash` source** — read code; pin a local checkout to the installed release.
5. **Existing code** — style consistency only.

### Do not answer from memory

For anything that may have moved (upstream APIs, macOS/SwiftUI): `context7`
(`resolve-library-id` → `query-docs`), then official web search. If both fail,
say so and mark the claim unverified — never present memory as checked. Check
CLI surface with `<cmd> --help`.

## 13. Reference docs — when to read them

- **[ARCHITECTURE.md](ARCHITECTURE.md)** — runtime schema, model gates, dot, process layer: § 2 locked stack + subprocess isolation, § 3 dot states, § 4 runtime contract.
- **[DESIGN.md](DESIGN.md)** — read before touching/verifying SwiftUI: § 1–2 tokens, § 2.11 layout, § 2.9 heights, § 2.7 bars, § 4 screenshots.
- **[.agents/skills/verify-changes](.agents/skills/verify-changes/SKILL.md)** / **[ui-verify](.agents/skills/ui-verify/SKILL.md)** — how to run the gates (§ 11) and check a visible change.
- **[.agents/skills/ready-done](.agents/skills/ready-done/SKILL.md)** (on trial) / **[fresh-review](.agents/skills/fresh-review/SKILL.md)** — may a task start, is it done; how to review. Tasks: GitHub issues. Critical path and risky: server start, stop, restart, crash, quit, take-over, saved settings. Proof: `make verify`, `make scan`; critical path also `make ui-vm-test`.
- **[.agents/project.md](.agents/project.md)** — this repo's facts for the shared skills. **[task-delegate](.agents/skills/task-delegate/SKILL.md)** — only when delegating; **[ui-mockup](.agents/skills/ui-mockup/SKILL.md)** — before any visible change.

## 14. Report format

Precedence: §14 governs task-report shape; ponytail governs diff size only.

Reply with these eight sections, in this order. Do not reorder or omit:

1. **Files read** — each file touched + one line of its pre-edit state.
2. **Plan** — the plan written before implementing.
3. **Changes** — file-by-file: what changed and why.
4. **Verification** — build; check scripts; runtime probe (live `:8000` or
   `Scripts/sample_status.py`, say which); UI check with the `dist/Splash.app`
   path; stale/nil handling if touching `StatusDTO`/polling. Cite evidence and
   method — unobserved is ⚠️ with reason; source-only is inference, not verification.
5. **Acceptance criteria** — each: ✅ (machine-checked) / ⚠️ (reasoned but unobserved) / ❌, with evidence.
6. **Deviations from AGENTS.md** — anything done differently and why. "None" is valid. Skipped required step = deviation; declare it here, not "not needed".
7. **New issues / incidental cleanups** — unrelated touch-ups with file paths, never silent.
8. **Open questions / risks** — anything needing a decision, including upstream findings.

## 15. Boundaries

### Never
- Do not make an optional `StatusDTO` key required.
- Do not treat `ready: false` + `status_stale` as server death.
- Do not edit or build the splash runtime repo from this repo's tasks.
- Do not claim success from `swift build` alone — assemble, relaunch, observe.
- Do not leave changes uncommitted upon completing a task.
- Do not commit or merge unless `make verify` is green — check, test, lint, no exceptions.
- Do not open a pull request before `make scan` is green (semgrep + qlty + gitleaks).
- Do not open a pull request that touches server start, stop, restart, quit or the model picker before `make ui-vm-test` is green.
- Outside contributors are exempt from the two rules above: CI runs the scan, and the maintainer runs `make ui-vm-test` before merging (see CONTRIBUTING.md).
- Do not commit on `main` — feature branches + PR; the agent may push its branch for review only with explicit user approval, and only a human merges to `main`. Direct or force-push to `main` needs explicit approval.
- Do not report a change as visible until `dist/Splash.app` is rebuilt **and** relaunched.
- Do not parse `splash serve` console lines for data `/status` provides.
- Do not put a sampling flag in `extraArgs` — it crash-loops the server.
- Do not add outbound network calls from the app; its only peer is the local splash server on `127.0.0.1`.
- Do not use `current_*_batch` or `frontend.active` as live in-flight gauges.
- Do not conflate the **service** and **agent** axes; `trayLook` is the only place they meet.
- Do not render an empty ring for "no data yet" — only for a down service.
- Do not make two dot states differ only by blinking.
- Do not put secrets, PII (emails, phones, physical addresses, private hosts/logs), machine-specific paths, usernames, or hardware in docs, commits, PRs, or issues.
- Do not commit a release version into `Resources/Info.plist` or write `CFBundleShortVersionString` from anything except the tag (CI) or `git describe` (local); `make-app.sh` stamps it.

### Ask first
- SPM dependencies: none get added without explicit approval.

## 16. Provenance

Shape follows the FerroxLabs template (Karpathy's four principles, Cherny's pruning, Anthropic's verification loops, [AGENTS.md](https://agents.md) open standard).
