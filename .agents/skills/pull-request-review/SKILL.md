---
name: pull-request-review
description: Merge-readiness review for a PR in THIS repo (splash-control). Verifies scope, gates, release class, and public-repo hygiene before human merge. Use when the user asks to review a pull request or confirm a PR is ready to merge.
---

# Pull Request Review

Project: Splash Control — public GitHub repo. Human merges; the agent never
pushes `main` and never merges.

## Checklist (all must hold)

Scope:
- One concern per PR: one user-visible change plus its required tests,
  mechanical compile fixes, and directly required call-site updates. No
  unrelated refactors, optional cleanups, formatting churn, or generated
  `dist/` artifacts in the diff.
- PR body states the user-visible delta, touched surfaces, and `Fixes #N`,
  or `Fixes: none` when no issue exists.

Correctness:
- `make verify` green on Swift tools 5.10 (check + test + lint, every one), and
  `make scan` green (semgrep + qlty + gitleaks, zero findings — re-run it on the
  PR branch, do not trust a run from before the last commit).
- Changed behavior covered by a regression test in the matching layer
  (`SplashControlKitTests` for kit/DTO, `SplashControlTests` for app logic,
  `lint:` pin + screenshot for layout a unit test cannot reach). A regression
  test counts only when it fails before the change and passes after, or
  directly exercises the changed behavior.
- `Package.swift` / `Package.resolved` unchanged unless the PR is about them;
  no new external SPM dependency without explicit approval.

Gates (in order):
- `make app` from a clean tree → quit running copy → relaunch
  `dist/Splash.app` → live process path resolves inside the dist bundle.
  Evidence must be local; CI output alone does not satisfy this gate. When the
  PR ships no app bytes, cite the byte-free diff and mark the gate N/A.
- Screenshot per touched view, inspected, described in the PR body and attached
  to the PR by the human at review (never committed).
  When no view changed, state that explicitly instead of attaching a screenshot.
  For process-only changes, cite `git diff --stat` and `git diff --check` as
  the byte-free evidence.
- Maintainer rewrite of a contributor branch (rebase to clear a conflict): only
  when the PR allows maintainer edits, only with `--force-with-lease` pinned to
  the head actually reviewed, and never once the head has moved since. The
  review then opens with old → new SHA, why, what survived (commits,
  authorship), and the author's recovery command
  (`git fetch && git reset --hard <fork>/<branch>`) — GitHub does not tell them
  their branch history changed.

Release:
- Commit prefixes predict the tag (`feat!`/`fix!` = major, `feat` = minor,
  `fix` = patch); `[skip-release]` only when the commit ships no changed bytes.
  Evaluate mixed PRs per commit and take the highest class among shipping commits.
- Version handling:
  - The version is **not stored**: `Resources/Info.plist` holds `0.0.0-dev` and
    `Scripts/make-app.sh` stamps the tag (CI) or `git describe` (local). A PR that
    edits `CFBundleShortVersionString` is wrong, however plausible the number.
  - The expected tag is still computed from the branch commits (`!` major,
    `feat:` minor, `fix:` patch) — state it in the PR body; do not commit it.
  - If `origin/main` gained a new release tag since the PR was opened, only the
    stated expected tag changes; no rebase-for-version is required.
- PR does not push `main` or mint tags out of band.

Hygiene (public repo):
- Read the PR body *and* its comment thread before judging: a linked
  verification comment is part of the PR. `gh pr view N --comments` covers
  issue comments, `gh api repos/{owner}/{repo}/pulls/N/comments` inline review
  comments, `pulls/N/reviews` the review bodies.
- Review the full diff and PR text; sampling is not sufficient. No secrets,
  tokens, PII (emails, phones, addresses, private hosts/logs), signing
  identities, machine-specific paths, usernames, or private URLs in commits,
  diffs, PR text, or comments. Here, “usernames” means a
  personal name in file content, a path, credential, or account identifier.
  Ordinary Git authorship metadata, and an upstream handle cited as issue/PR
  ownership, are not violations.
- Branch current with `main`, mergeable without conflict.

## Output

Write the full review to `issues/reviews/<branch>-<lens>.md` (gitignored, so it
stays local; create the folder if missing; `<lens>` is the reviewer's focus,
e.g. `correctness`, `design`, `docs`, or `full`). Overwrite on re-review. The
file holds every finding with file:line on the reviewed SHA, a concrete
failure scenario, and severity (🔴 Blocker / 🟡 Major / 🟢 Nit), plus the files
checked. The final message is a **summary only**: verdict, counts per
severity, one line per Blocker/Major, and the file path. Never paste the whole
review into the message, never end without the file written.

Multi-reviewer (EGM) runs: one fresh reviewer per lens, same SHA, read-only,
no `make` in a shared checkout. The orchestrator verifies each Blocker/Major
against the code before relaying it and writes the merged report to
`issues/reviews/<branch>-summary.md`. Each finding in it gets an outcome (fixed in <sha> / rejected: <reason>);
once every finding has one, report the outcomes in chat and delete that
branch's review files — they are working notes, not an archive.

Verdict first: ready / ready-with-nits / not-ready. Then per-group pass/fail
with evidence (gate output, test name, screenshot, probe). File nits as
follow-ups, never silently expand the PR. End with the expected release class.

Close with readiness and the tag, never with merge authority:
"Ready to merge; merging tags vX.Y.Z." A contributor cannot merge in this
repo, so the review never hands them that line.
