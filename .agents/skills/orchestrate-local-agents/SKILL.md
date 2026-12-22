---
name: orchestrate-local-agents
description: How the orchestrator splits work and briefs local splash agents (the provider's splash/default model — whatever the server has loaded). Load before delegating any task; implementing agents never need it.
---

# Orchestrating local agents

Delegated agents run on the local splash server (`splash/default`). Always
dispatch to that default model: never another Splash model id, and never a
cloud model for this workflow. They are
fast per token but have small working memory: they stop early, lose track in
long threads, and repeat expensive checks. Design every task for that.

## 1. Task size
- One concern, at most ~3 files, ~15 minutes. "Engine helper + its tests" is
  one task; "the view that uses it" is the next.
- A fix after a review is a **new** small task with a fresh context, never more
  messages into a long-running thread. Mid-task steering only to unblock
  (e.g. point at a tool), never to add scope.
- One agent at a time edits Swift or runs `make` in a shared checkout — the
  orchestrator included: every build compiles all files, so a second writer
  breaks the first one's gates mid-edit. Parallel Swift work gets
  `isolation: "worktree"`. Read-only reviewers that run no `make` may run
  alongside; docs-only edits may run beside a builder.

## 1b. Pick the model by task shape (owner-approved, 2026-12-22)
- Mechanical, many files (replace a token at 20 call sites, rename, docs
  sweep): a fast hosted model the owner approved (`opencode/deepseek-v4.1-flash-free`,
  Antigravity `gemini-4-hydrogen`). Local splash/default took 26 min for one.
- Small, focused logic or UI with a mockup: `splash/default` (free, local).
- Read-only reviews: a different model family than the one that wrote the code.
- Before a `splash/default` task, check the GPU is free: other projects run
  splash sessions too (2 lanes, one GPU). Busy = an OpenCode session on the
  splash provider updated in the last 60 s:
  `sqlite3 -readonly ~/.local/share/opencode/opencode.db "select title from session_v2 where model like '%\"splash\"%' and time_updated > (strftime('%s','now')-60)*1000"`.
  Busy → use a hosted model or wait; never stack a third.
- Quota hit: fall back to `splash/default`, never silently to another provider.

## 1c. Make the brief do the searching
Paste the `rg` hits (file:line) and the exact before/after for each site; an
agent that has to discover call sites spends most of its time reading.
Screenshots only for views the change touches.

## 2. Brief template (~15 lines)
1. Goal in one sentence, plus "done when" (observable).
2. Files you own / files you must not touch.
3. Exact signatures to call or add (copy them from the code; no "find the API").
4. The 3–5 DESIGN.md / AGENTS.md rules that apply, pasted — not "read DESIGN.md".
5. For UI: the mockup section's HTML fragment pasted verbatim plus the
   matching DESIGN.md § 2.14 rows, not a description of the look.
6. Commands: "Follow the `verify-changes` skill (and `ui-verify` for visible
   changes)." Paste its two hard lines: `make quick TESTS=<suite>` per edit,
   one `make verify` at the end with `git diff HEAD | shasum`.
7. Fixed lines: "Never end your turn while a command runs." "No commit, no
   push, no git writes." "Never stop the splash server or quit the tray app;
   `make reload-ui` is the only allowed restart; never start a benchmark."
8. Fixed line: "Save edits before running gates. If a make moves to the
   background, report the current state — never end on 'waiting…'."
9. Comparisons/detection: name the form both sides are compared in
   (normalize `262144`≡`256K`, repeated flags = all values) and what is ignored.
10. UI acceptance: per mockup row ✅/❌ plus measured spacing in pt vs the
   before screenshot (±2 pt); states behind a click listed as "⚠ needs a click".
11. Option lists/pickers: tests for nothing selected, selected-in-list,
   selected-not-in-list.
12. Report: 3–5 lines (what changed, gate output, open risk).
13. Fixed line: the BLOCKED rule from `verify-changes` § 5, pasted verbatim.
   The orchestrator removes the cause, then re-delegates a narrower task.
14. Orchestrator side of the gates: `verify-changes` § 3.

- Review briefs: name the lens and the SHA, require the report file
  `issues/reviews/<branch>-<lens>.md` and a summary-only final message
  (pull-request-review skill, Output).

## 3. Who verifies what
- Agent: builds, `make quick` per edit, one `make verify` at the end, `make app`.
- Orchestrator, after every task: `verify-changes` § 3, then for visible
  changes `ui-verify` against the approved mockup. Each difference is fixed or
  accepted by the user.
- Never accept "done" from the report alone: check the diff exists and the
  gate output is real.

## 4. Failure handling
- Agent ended early / says "running in background": verify the tree yourself;
  finish small remainders directly, otherwise re-delegate a narrower task.
- Two failed attempts at the same task: stop, re-think the split or the spec.
- AX/UI automation dead-ends: never let an agent spend more than one turn on
  it — add or fix a Make target instead.

## 5. Learnings (one line per real mistake)
- Two Swift agents (plus the orchestrator) built in one checkout: gates broke
  on each other's half-saved files and an agent ended on "waiting" (2026-12-22).
- Briefs must point at the approved mockup as THE spec and the orchestrator
  must compare against it; summarizing it from memory built the wrong axis.
- Accepting a design-system deviation from an agent without the user
  silently degraded the UI; such choices go to the user.
- Read this skill before the first brief of a session: briefs that banned
  `make reload-ui` left every UI report "⚠ unobserved" (2026-12-21).
- A feature spanning views (e.g. "restart needed") gets one inventory and one
  mechanism before any brief; per-row variants were built then thrown away.
- Explain a displayed number only after reading the code that produces it.
- Before appending to a file, read its end: tests appended inside a function broke `make verify`.
- UI spikes use `make snap-view SNAP=<case>` (offscreen, exits); never a standalone app — one hung the shell. Crop with `make screenshot … CARD=<slug>`.
