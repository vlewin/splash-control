---
name: task-delegate
description: How the orchestrator gives a task to another agent, accepts its report and has it reviewed. Read before writing a brief, answering an agent, handling a report or starting a review.
---

# Delegate a task

Shared skill. It names no project and no tool. Project facts (model,
risk classes, skills to name, commands, hard bans, learnings): `.agents/project.md`. Commands of
the place you run in: skill `runtime` if the project has it, else the project file.

## 1. Who
Only the orchestrator delegates, one level deep. It plans, briefs, checks and accepts; it writes
no app code. An agent that received a brief does the work itself and starts no agents. The role
is the first line of the brief and means the same in every agent program.

Local agents share one model server: at most 2 at once over **all** projects, coding and reviews
together. First a review that blocks a delivery, then the current task. Small read-only work the
orchestrator does itself.

`scripts/agent_check.py` (in a project: `.agents/scripts/`):
- `running` before every start: "WAIT" means wait.
- `stuck` finds agents in a loop, silent, or over 45 minutes. Run it at every five-minute check (section 2).
- `check <brief> --thinking <the project's level>`: "NO" means fix the brief; the size warning means
  split it if you can. Above `low` it asks for `--reason`; "project default" is a valid one.
- `times --worktree <folder part>` before you say "over the limit" and for every time you log. Never guess.

## 2. What your agent program must offer
- Start an agent with an **empty context** and the **project's model**. A built-in subagent may
  run on another model: check before you use it.
- Pass the **developer profile and model from the project file** in every start of a developer agent.
  Leaving it out gives the agent your own profile, without an error. None named there: ask.
- Give it its **own worktree**, or create one and name it in the brief.
  Commands that write, `sync.py` too, get the path of the worktree, not of the main checkout.
- `pi <word>` is no subcommand: it starts another agent with that word as its task. Look things up with `pi --help`.
- Return its **final report** and tell you when it ends. After the start, end your turn:
  no `sleep`, no waiting loop. While you wait inside a turn, messages do not reach you and
  `agent_check.py` counts you as a busy agent, so the second place stays empty.
- **Wake you every five minutes while there is work** (a schedule of your agent program). At each check:
  1. Run `stuck`, read the agent's last steps, ask "closer to the goal than last time?" No: steer once with a concrete
     next step. Still no at the next check, or over 45 minutes: stop it, keep its commit and proof, hand out only the rest.
  2. A task from the "Do" list is ready and a place is free: start it now. The list has at most 5 items, in order;
     finish and install before you begin the next. New finds go to "Later"; only the owner or the advisor moves them up. No place: leave the schedule on.

  Switch it off only when no agent runs **and** every open task is finished or waits for a decision of the owner or
  the advisor. Then send the advisor that list first. Waiting for a place is no reason to switch it off.
  At **every** agent start, look the schedule up: it must be on and bound to **your** thread. None there, or it belongs to
  an earlier orchestrator thread: make your own and switch the old one off. After a restart of the agent program,
  first check which agents still run.
- Send it a follow-up, and stop it.

If one is missing, say so. Do not improvise.

## 3. Before
- Shared files are current: `sync.py . --check` from the shared repo, if it is on this machine
  (path: project file). Behind: sync first. A copy changed here: move the change to the shared repo.
- The task is Ready (skill `ready-done`) and not already solved.
- No open dependency, and nobody else edits the same files. One agent writes per checkout.
- New page or new design: the user has approved the picture.
- Another model than the project's is an exception: tell the user which and why first.
- Size: one concern, about 3 files, about 15 minutes of coding. Larger: split it.

## 4. The brief, about 15 lines
XS and S: points 1, 2, 3, 6, 8, 9 and 10 in one line each, plus the facts you already have.

1. Role, then `Read first:` with the **path** of each skill file. A skill you do not name is
   usually not read.
2. Goal in one sentence, and "done when" as something you can observe.
3. Worktree, branch, start commit.
4. Files it owns, files it must not touch.
5. Facts you already know: file and line, exact signatures. Do not make it search. Timing or order
   problem: also the design (which state, who owns it, which orders must work).
   Old tests that expect the old behaviour: name them and say what they must expect now.
6. The size with its target time, and the real build and test commands, pasted. Proof for XS and S: the light path in
   `ready-done`, nothing more. Else: build once, at most 3 runs of the new version and 1 of the old.
   While working, run only the tests of the changed part. Name the corner cases to leave out
   (`ready-done`, "Good enough, move on").
7. Visible change: the approved picture and its design rules, word for word. Name the folder for proof pictures:
   they stay until the card is accepted and delivered; the cleanup covers only other temp files.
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
One review per task by one fresh agent (skill `fresh-review`). Nobody
reviews their own work or gets your opinion or the chat in the brief.

Size, number of reviews and time limits: skill `ready-done`, section 1.

- Reviewer brief: lens, normal or risky, task, start and end commit, files, and the
  implementer's evidence word for word.
- Check each serious finding in the code yourself, then fix it or reject it with a reason.
- Over the time limit: ask once for the report. No answer in 2 minutes: stop it, use its log.
- Code changed after a review: a fresh reviewer checks only the difference (light path: the same reviewer).
- Review passed: install at once. Never hold a finished change for another one, and never wait for
  the owner unless the project file says so.

## 7. When it goes wrong
- Ended early: check the files yourself, then hand out only what is left.
- First failed attempt, or over the target time of its size: no new agent yet. Read the failing test and the code
  yourself, at most 10 minutes: is the code wrong, or is the demand impossible? Unclear: ask the advisor at once.
  Then the **same** agent gets the exact answer. A new agent reads everything again; take one only if the old one is gone.
- In every brief: "The same command with the same result twice: do not run it again. Try one other way,
  then report NOT PROVEN with the output." A time limit on commands does not stop a loop of fast commands.
