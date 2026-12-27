# Project facts for the shared skills
The shared skills name no project. What they need to know about this one is here. Rules for the
code stay in `AGENTS.md`, everything about the look in `DESIGN.md`.

## Model
Local `splash/default` does the main work; never another local model id. Another model is an
exception: name it and the reason to the user first. Quota or outage never switches the provider
silently.

Developer agents: `delegate_task` with `providerInstanceId: pi_developer`, model `splash/default`,
in every start. Without it the agent silently gets your own profile. Reviewers and the orchestrator: `pi`.

## Risky
Server start, stop, restart, crash, quit and take-over, the model picker, saved settings.

## Name these skills in a brief, with their path
- Every code change: `.agents/skills/verify-changes/SKILL.md`. Paste its BLOCKED rule (§ 5).
- Visible change: `.agents/skills/ui-verify/SKILL.md`, `.agents/skills/ui-mockup/SKILL.md`
- Review: `.agents/skills/fresh-review/SKILL.md`

## Commands
| When | Command |
| --- | --- |
| Per edit | `make quick TESTS=<suite>` |
| Once at the end | `make verify`, then report `git diff HEAD \| shasum` |
| Bundle must change | `make app` |
| Load a visible change | `make reload-ui`, the only restart an agent may do |
| Before a pull request | `make scan`; risky changes also `make ui-vm-test`, run by the orchestrator |
| A card that changes the window, the toolbar or a dialog | `make ui-vm-switch` before the card is done |

The last row exists because the Ask panel's toolbar button broke the VM's dialog read for hours: the
full VM test was only required before a pull request, so a card that changed the window shipped red.
`make ui-vm-switch` runs the model switch flow alone (about a minute in the VM).

Bare `swift build` or `swift test` fails: the Makefile sets the toolchain.

## Shared files
The files listed in `.agents/shared.json` are copies from a shared repo. Never edit them here: say what
should change, and it is changed there and synced. Facts of this repo belong in this file.

## Delivery
A passed review does not deliver anything here. Only the user merges, and a merge with `feat:` or `fix:`
publishes a release. Before that the "Before a pull request" row above is green, `make ui-vm-test`
included for everything under "Risky", whatever the size of the task.

## Thinking level
`low` for work that copies a pattern (a trial, compare after about 5 tasks). More needs a reason.
Every coding brief says: "The decisions are made. Start editing after reading the files."

## One agent only
Every build compiles all files, so only one agent, the orchestrator included, edits Swift or runs
`make` in a checkout. Other Swift work gets its own worktree. Reviewers run no `make`.

## Hard bans, copy into every brief
- No commit, no push, no other git writes.
- Never stop or signal the `splash` server, never quit the tray app, never start a benchmark.
- No clicks, menus or dialogs on the user's Mac without their yes; use the VM.
- Never end on "waiting": save edits before a gate and report the state you have.

## Put in the brief when it applies
- The `rg` hits as file:line, with before and after for each place. An agent that has to search
  spends most of its time reading.
- Comparisons: the form both sides are compared in (`262144` = `256K`, repeated flags = all
  values) and what is ignored.
- Pickers and lists: tests for nothing selected, selected in the list, selected but not in it.
- Visible change: the matching `DESIGN.md` § 2.14 rows, pasted. The report gives ✅ or ❌ per
  mockup row, the spacing in pt against the picture before (±2 pt), and "⚠ needs a click" for
  hidden states.

## Mockups
- Design file: `DESIGN.md`. Shapes § 2.6, bars and verdicts § 2.14, control widths § 2.15.
- Mockup files: `docs/mockups/<feature>.html`, one per feature. Real screenshots for BEFORE go to
  `docs/mockups/shots/` and stay out of git.
- Real view with sample data, off screen: `make snap-view SNAP=<case>` (`DARK=1` for dark)
- Tray menu: `swift Scripts/menu-render.swift <spec.json> <out.png>`
- Running app: `make screenshot VIEW=<tab>` (`CARD=<slug>` crops one card)

## Learnings, one line per real mistake
- Two agents and the orchestrator built in one checkout: gates broke on half-saved files.
- A mockup summarised from memory built the wrong axis. The approved picture is the spec.
- A deviation from the design accepted without the user made the UI worse. It is their choice.
- A feature across several views gets one inventory and one mechanism before the first brief.
- Explain a displayed number only after reading the code that produces it.
- Read the end of a file before appending: tests inside a function broke `make verify`.
- UI spikes use `make snap-view`, never a standalone app: one hung the shell.
- A clicking agent gets one turn. After that, add or fix a Make target.
- No `withUnsafeContinuation` in tests: a lost resume hangs the suite forever; `withCheckedContinuation` behind one lock traps a double resume instead.
- Every full test run gets a timeout: a hang ends with a readable log instead of holding the run (release CI: `timeout-minutes`).
