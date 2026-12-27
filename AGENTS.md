# AGENTS.md
The working contract for humans and AI agents changing this repository. Read it
in full at session start; § 13 names the further document for each kind of work.

If a task prompt conflicts with this file, **stop and report the conflict**.
**Working code only. Finish the job. Plausibility is not correctness.**

## 0. Non-negotiables
These win over everything else in this file:

1. **No flattery, no filler.** Start with the answer or the action.
2. **Disagree when you disagree.** If a premise is wrong, say so before doing the work.
3. **Never fabricate** paths, hashes, API names or test results. Read the file, run the command, or say you don't know.
4. **Stop when confused.** Two plausible readings: resolve them in the code or ask (§ 8), never pick silently.
5. **Touch only what you must.** Every changed line traces to the request.

## 1. Before writing code
- State the plan first; non-trivial work gets numbered steps with a check each.
- Read the touched files and their callers. Match existing patterns.
- Say your assumptions and the tradeoffs out loud (one-line diffs are exempt).

## 2. Simplicity
The minimum code that solves the stated problem: no unrequested features,
options or abstractions, no handling of impossible errors. If 200 lines could
be 50, rewrite before showing. Prefer deleting code to adding it.

## 3. Surgical changes
- Do not improve, reformat or refactor code outside the task.
- Mention pre-existing dead code, do not delete it. Remove what your own change orphaned.

## 4. Goal-driven execution
Turn the request into something you can verify (a bug fix starts with a failing
test, a refactor keeps the suite green, "faster" needs a benchmark). State the
success criteria, write the check, run it, read the output. If it fails, fix the
cause, not the test, within § 6's stop bound.

## 5. Tool use and verification
### 5.1 Codebase discovery
Raw `rg` plus targeted reads, or a read-only `research` agent via `delegate_task`.

### 5.2 Rust Token Killer (`rtk`)
Optional for noisy listings. Run `rg`/`gh`/`brew` existence checks (`rtk` hides
empty searches) and `make`/`swift test`/`git`/diagnostics directly.

### 5.3 Verification principles
- Run the code instead of guessing about it. Never report "done" from a diff that looks right.
- Fix root causes; suppressing an error is not fixing it.
- UI changes: screenshot before and after, describe the difference (`ui-verify` skill). If Accessibility blocks a step, ask the user and report ⚠️ until it is observed.
- Read logs and stack traces whole. Explain every error or warning in the report, never drop one silently.

## 6. Session hygiene
**After two failed corrections on the same issue, stop**: summarize what you
learned and ask for a reset with a sharper prompt.

## 7. Communication style
Direct and concise: two or three short paragraphs unless asked for depth. No
restating the question, no closings, no emoji, no unprompted headers.

## 8. When to ask, when to proceed
**Ask** when two readings change the output; when the change touches something
load-bearing, versioned or with a migration path; when you need a credential or
production resource; when goal and literal request conflict.

**Proceed** when the task is trivial and reversible, the code or a command
answers the question, or the user already answered it this session.

## 9. Project learnings
One-line rules; tighten an existing one instead of duplicating it.

- Never commit or push without explicit user approval: stage, show the diff and proposed message, wait.
- Never start a shell-command line with `=` (zsh expands it); use `---` as separator.
- Never evaluate O(N) bucketing or geometry inside Chart/ForEach mark closures; hoist it before the builder.
- Never run an interactive git command in the background; run it in the foreground with `GIT_EDITOR=true`.
- Never stop the `splash` server: the agent runs on it. UI tests that open menus or restart it need a yes first (Tests/UI/README.md). Load a rebuilt UI via **Restart Splash Control** (Developer Tools): it sets `keepServerOnQuit`, so the app pid changes and the splash pid does not. If the running copy predates it, announce a restart and choose **Keep Running**.
- Test pickers/option lists in three states: none, selected-in-list, selected-not-in-list.
- `git fetch` and merge `origin/main` into the PR branch right before creating a PR; report the behind/ahead count.

*Rotation*: ≤ 10 entries; delete lines whose removal causes no mistake.
*Size budget*: ≤ 12 KB. New detail goes to a skill or reference doc.

## 10. Project context & invariants
A macOS menu-bar app that starts, monitors and controls a local `splash` server
(`GET /status` on 127.0.0.1), with seven tabs (Live, Metrics, Statistics, Logs,
Clients, Settings, Info). **No backend of our own:** the runtime lives in
`incoai/splash`; never edit it here. Tag upstream findings.

### Locked stack
- **Swift 5.10**; `SplashControl` app + `SplashControlKit` logic library.
  **New logic goes into the kit** (Foundation only, PR-tested on Linux); the app
  holds only UI and macOS integration.
- **Platform floor**: `.macOS("26.4")` in `Package.swift` (the runtime's Apple
  M3+ / macOS 26.4+ floor); keep Info.plist's `LSMinimumSystemVersion` in sync.
- **UI**: SwiftUI + AppKit menu bar (`TrayController`). **Zero external SPM dependencies.**
- **Build**: the Makefile delegates to `Scripts/` and holds no logic.

### House rules
- `StatusDTO` is a **mirror of the server schema**, not our domain model. Conversions happen in `StatsModel`/views.
- One concern per file; split a view past ~600 lines of new UI.
- Never commit `.build/`, `dist/`, `*.log`, `issues/`, or the injected `server.py` (local instrumentation in the Homebrew Cellar).
- Docs stay environment-agnostic: `~/…` or repo-relative paths.
- Incidental cleanups are minimal, in-task and listed with paths in the report.
- No checklist files: state lives in git history, the report goes to chat (§ 14).

## 11. Verifying your work
How to run the gates: the `verify-changes` skill. How to load and check a
visible change: the `ui-verify` skill.

```sh
make quick    # per edit: build + TESTS=<suite> + lint changed files
make verify   # once at the end: check + test + lint, all green
make scan     # semgrep + qlty + shellcheck + gitleaks; mandatory before a PR
make pre-pr   # fmt, then verify, then scan
make app      # assemble dist/Splash.app
make screenshot VIEW=settings   # live|metrics|stats|logs|settings|info; THEME=light|dark
```
- Kit and app logic use Swift Testing (`make test`; PRs run only the kit tests, on Linux). The Makefile defaults to Homebrew Swift because CLT lacks `Testing` (`SWIFT_TOOLCHAIN=…` overrides). The rendering layer has no runner; static `lint:` greps in `check_core.sh` pin its shapes. Fixtures: `Tests/Fixtures/`.
- DTOs use explicit `CodingKeys` for snake_case. `make lint` must be clean.
- `swift build` writes `.build/`; only `make app` produces `dist/Splash.app`, which is the app. Rebuild it after behaviour, UI or Settings changes; UI-visible changes also need relaunch and inspection.
- A screenshot proves **appearance** only; prove **state** (field text, config file, key routing) through System Events. No pixel parsing, no coordinate clicks.
- Read [DESIGN.md](DESIGN.md) before touching any SwiftUI view. If code disagrees with it, fix the code.

### Done means
`make verify` green, `dist/Splash.app` rebuilt (relaunched and inspected for UI
changes), everything committed on a feature branch with explicit approval (§ 9),
report as in § 14.

### Commits and version
- Subject under 72 chars, conventional prefix (`feat:`, `fix:`, `docs:`, `refactor:`, `chore:`, `style:`, `test:`); the body explains why. One concern per commit.
- The version comes from the tag, never from a PR. `release.yml` mints it from the prefixes (`fix:` patch, `feat:` minor, `!` major, others nothing); `make-app.sh` stamps `CFBundleShortVersionString` and `CFBundleVersion`. `Resources/Info.plist` keeps `0.0.0-dev` and changes only for other keys.
- `make release-local` is only for a run that got no macOS runner; publishing needs approval.

## 12. Sources of truth
In this order, above any global tool default. Flag contradictions.

1. For schema and behaviour the **live server** (`curl -s http://127.0.0.1:8000/status`) wins over every document.
2. **This file & [ARCHITECTURE.md](ARCHITECTURE.md)**: process, conventions, runtime contract.
3. **[DESIGN.md](DESIGN.md)**: tokens, colours, typography, alignment.
4. **`incoai/splash` source**, pinned to the installed release.
5. **Existing code**: style only.

Do not answer from memory about anything that may have moved (upstream APIs,
macOS/SwiftUI): `context7`, then official web search, `<cmd> --help` for CLIs.
If all fail, mark the claim unverified.

## 13. Reference docs: when to read them
- **[ARCHITECTURE.md](ARCHITECTURE.md)**: runtime schema, model gates, process layer. § 2 stack and subprocess isolation, § 3 dot states, § 4 runtime contract.
- **[DESIGN.md](DESIGN.md)**: before touching or verifying SwiftUI. § 1–2 tokens, § 2.7 bars, § 2.9 heights, § 2.11 layout, § 4 screenshots.
- **[verify-changes](.agents/skills/verify-changes/SKILL.md)** / **[ui-verify](.agents/skills/ui-verify/SKILL.md)**: gates and visible changes.
- **[ready-done](.agents/skills/ready-done/SKILL.md)** (on trial) / **[fresh-review](.agents/skills/fresh-review/SKILL.md)**: may a task start, is it done; how to review. Tasks: GitHub issues. Critical path and risky: server start, stop, restart, crash, quit, take-over, saved settings. Proof: `make verify`, `make scan`; critical path also `make ui-vm-test`.
- **[.agents/project.md](.agents/project.md)**: this repo's facts for the shared skills. **[task-delegate](.agents/skills/task-delegate/SKILL.md)**: the orchestrator reads it before every card; it writes no app code itself. **[ui-mockup](.agents/skills/ui-mockup/SKILL.md)**: before any visible change.

## 14. Report format
These eight sections, in this order, none omitted:

1. **Files read**: each touched file + one line of its state before.
2. **Plan**: as written before implementing.
3. **Changes**: file by file, what and why.
4. **Verification**: build, check scripts, runtime probe (live server or `Scripts/sample_status.py`, say which), UI check with the bundle path, stale/nil handling if touching `StatusDTO`/polling. Cite evidence; unobserved is ⚠️ with a reason.
5. **Acceptance criteria**: each ✅ (machine-checked) / ⚠️ (reasoned, unobserved) / ❌, with evidence.
6. **Deviations from AGENTS.md**: what and why, including skipped steps. "None" is valid.
7. **New issues / incidental cleanups**: with file paths.
8. **Open questions / risks**: decisions needed, upstream findings.

## 15. Boundaries
### Never
- Commit or merge unless `make verify` is green; open a PR before `make scan` is green.
- Open a PR that touches server start, stop, restart, quit or the model picker before `make ui-vm-test` is green. (Outside contributors are exempt from the scan and VM rules: CI scans, the maintainer runs the VM test, see CONTRIBUTING.md.)
- Commit on `main`. Feature branches + PR; pushing a branch needs explicit approval, only a human merges, direct or force-push to `main` needs explicit approval.
- Report a change as visible before `dist/Splash.app` is rebuilt **and** relaunched.
- Make an optional `StatusDTO` key required, or treat `ready: false` + `status_stale` as server death.
- Parse `splash serve` console lines for data `/status` provides, or use `current_*_batch` or `frontend.active` as live in-flight gauges.
- Put a sampling flag in `extraArgs`: it crash-loops the server.
- Add outbound network calls; the app's only peer is the local splash server on `127.0.0.1`.
- Conflate the **service** and **agent** axes; `trayLook` is the only place they meet.
- Render an empty ring for "no data yet" (only for a down service), or make two dot states differ only by blinking.
- Put secrets, PII, private hosts/logs, machine-specific paths, usernames or hardware in docs, commits, PRs or issues.

### Ask first
- Any SPM dependency.
