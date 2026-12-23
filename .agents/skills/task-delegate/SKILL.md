---
name: task-delegate
description: How the orchestrator gives a task to another agent, accepts its report and has it reviewed. Read before writing a brief, answering an agent, handling a report or starting a review.
---

# Delegate a task

Shared skill, version 1 (2026-12-23). It names no project and no tool. Project facts (model,
risk classes, skills to name, commands, hard bans, learnings): `.agents/project.md`. Commands of
the place you run in: skill `runtime` if the project has it, else the project file.

## 1. Who
Only the orchestrator delegates, one level deep. It plans, briefs, checks and accepts; it writes
no app code. An agent that received a brief does the work itself and starts no agents. The role
is the first line of the brief and means the same in every agent program.

## 2. What your agent program must offer
- Start an agent with an **empty context** and the **project's model**. A built-in subagent may
  run on another model: check before you use it.
- Give it its **own worktree**, or create one and name it in the brief.
- Return its **final report** and tell you when it ends. Never poll.
- Send it a follow-up, and stop it.

If one is missing, say so. Do not improvise.

## 3. Before
- The task is Ready (skill `ready-done`) and not already solved.
- No open dependency, and nobody else edits the same files. One agent writes per checkout.
- Visible change: the user has approved the picture.
- Another model than the project's is an exception: tell the user which and why first.
- Size: one concern, about 3 files, about 15 minutes of coding. Larger: split it.

## 4. The brief, about 15 lines
1. Role, then `Read first:` with the **path** of each skill file. A skill you do not name is
   usually not read.
2. Goal in one sentence, and "done when" as something you can observe.
3. Worktree, branch, start commit.
4. Files it owns, files it must not touch.
5. Facts you already know: file and line, exact signatures. Do not make it search.
6. The real build and test commands, pasted.
7. Visible change: the approved picture and its design rules, word for word.
8. The hard bans that apply here.
9. "Never end your turn while a command runs. If blocked, report the cause and stop."
10. Report: what changed, test output, open risks, 3 to 5 lines.

Do not retell the rules of a skill: a second version is how contradictions start.

## 5. The report
- A report is a claim. Check that the change exists and the test output is real.
- Check side effects first: main branch, the user's app, processes, files, permissions.
- Problems outside the task: note them for the user. Start them only after their yes.
- A real mistake becomes one line in the project's learnings. If it happens again, replace a
  rule or add a script check; do not add a second rule.

## 6. Review
A fresh agent with one question (skill `fresh-review`), one reviewer after the other. Nobody
reviews their own work or gets your opinion or the chat in the brief.

| Task | Before coding | Before merging |
|---|---|---|
| Normal | none | `correctness` |
| Risky or hard to undo | `readiness` | `correctness`, `safety` |
| Visible change | `readiness` if large | `correctness`, `ui` |
| Docs only | none | none |

- Reviewer brief: lens, normal or risky, task, start and end commit, files, and the
  implementer's evidence word for word.
- Check each serious finding in the code yourself, then fix it or reject it with a reason.
- Over the time limit: ask once for the report. No answer in 2 minutes: stop it, use its log.
- Code changed after a review goes to a fresh reviewer.

## 7. When it goes wrong
- Ended early: check the files yourself, then hand out only what is left.
- Two failed attempts: stop and rethink the split.
