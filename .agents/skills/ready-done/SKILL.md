---
name: ready-done
description: Decides whether a task may start (Ready) and whether it is finished (Done). Read before starting or handing out a task, before calling one finished, and when a criterion turns out wrong.
---

# Ready and Done
"The task" is the written work item. For trivial or small normal work, the owner's message or the
pull request text is enough. The project file names where tasks live, how Ready is marked, the
critical path, the risky areas and the exact commands.

Check files and output yourself; a claim in a report is not proof.

## 1. Size of the task
The only place that defines sizes. The orchestrator sets the size in one minute and writes it on the
task; the owner can overrule it.

| Size | What it is | Before coding | Review of the change | Target |
|---|---|---|---|---|
| **XS** | text, colour, typo, docs | nothing | none; the builder looks at the result | 15 min |
| **S** | icon, menu order, simple bug; one place, one obvious result | nothing | one, 5 min | 30 min |
| **M** | new behaviour or a new page | plan of 5 lines; new page: a picture for the owner, without waiting | one, 10 min | 90 min |
| **L** | several areas change, or a stored format | plan and pictures, one `readiness` review, the owner's OK | one per part, 10 min | a usable part every 90 min |
| **XL** | redesign, new engine, new platform | do not build: split it into M and L tasks; the owner approves the split | per task | plan in 1-2 hours |

**Risk is separate from size.** Could it lose user data or work in progress, open a security hole or
break the critical path? Then it is at least M, and the review also asks the `safety` questions.
Visible change: the review also asks the `ui` questions. Always one reviewer.

- In doubt between two sizes: the smaller one, unless there is a risk.
- It grows while working: move it up one size and tell the owner.
- Target = from order to installed. Missed: write the reason in five words with the times.
- XS and S skip section 2, except "Problem" and "Free".

## 2. Ready: before any code
- [ ] **Problem:** what happens, what should happen, and the cause. Cause unknown: the task is
  to find it, not to fix it.
- [ ] **Criteria:** each can be seen or measured, and names the proof that will run.
- [ ] **Scope:** what changes, what must not change, and where else the same defect is.
- [ ] **Current:** the named files and commands exist and behave as described. Write down the
  version you checked. Not already fixed.
- [ ] **Free:** no open blocker or question, and no other running task changes the same behaviour.
- [ ] **Size** is set, with risk yes or no.

One box open: not Ready. Fix the task or ask.
Work starts later and the named files changed since: check "Current" and "Free" again.

## 3. While working
A criterion or the cause turns out wrong: stop, correct the task, say what changed, check Ready
again. Never bend a criterion to fit the code. Other defects you find become their own notes;
never part of this task.

## 4. Done: all of it, always
- [ ] **Every criterion is proven by something that ran** on this version. Name command and result.
- [ ] A bug fix has a proof that failed before the fix and passes after it.
- [ ] The review of its size passed. Each finding is fixed, or rejected with a reason.
- [ ] Code changed after a review is reviewed again.
- [ ] Project checks are green on the version that lands: the merge, or the branch with the latest
  main merged in. Main moved since: repeat. If the app changed, the built app was checked.
- [ ] Critical path touched: its tests ran, including crash, stop, restart and quit.
- [ ] Written down: what the user will notice, what is unproven, and if a merge starts a release,
  whether it is published yet.

**Only read, not run:** mark the criterion "read only". It counts only after the owner's OK.
**Needs the owner's eye:** the task stays open as "waiting for the owner".
A check that hangs has failed. A retry that passes is no pass until the first failure is explained.

## 5. Who decides
- Whoever wrote the code never decides Done alone.
- Only the owner can skip a Ready or Done point. Write down their words.
  Silence is not an OK.

## 6. Report
```text
Ready: YES | NO · Size: <XS-XL>, risk yes|no · Checked version: <sha> · Open: <points>
Done:  YES | NO | WAITING FOR OWNER · Version: <sha>
  #1 ran: <command> -> <result>
  #2 read only: <file:line>, owner OK: yes | no
  Unproven: <what> | none
```
