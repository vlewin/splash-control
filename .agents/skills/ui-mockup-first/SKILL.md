---
name: ui-mockup-first
description: Design UI/UX changes as approved HTML mockups before writing SwiftUI. Use whenever the user asks to design, redesign, improve, or rework a view, tab, section, panel, menu, or interaction — even when it sounds small — or whenever a task has more than one plausible UI direction. Produces a mockup artifact under docs/mockups/ plus one explicit recommendation. Trivial copy/token fixes are exempt.
---

# UI mockup first

A mockup is cheaper to reject than a SwiftUI view. This skill turns
"should the UI look like X?" from a conversation into a picture the user can
react to, and forces the design question to be answered from evidence
(whys, tokens, real data) before any code is written.

## Exemption

Skip the whole loop for changes with one obvious shape: a copy fix, a token
swap, a spacing tweak, a one-line label. Say in the report that the
mockup loop was skipped. Everything with a real design choice goes through
the loop, even if the user frames it as small — framing is not evidence.

## Small changes: inline preview

A change confined to one row, tile, caption, bar state or button behaviour
does not need a mockup file: render an inline HTML preview in chat (before/
after, or each state side by side, in the user's current appearance, with
explicit text colors) and wait for approval. New screens, new shapes and
pattern changes still get the full loop and a file in `docs/mockups/`. When
an approved inline preview contradicts a mockup file or DESIGN.md, update
those to match before building.

## Process

### 1. Ground in reality

Read the touched view code, DESIGN.md (tokens are the source of truth), and
live data where relevant (curl the local server, existing fixtures). The
mockup must show the app's real sections, real column names, and realistic
numbers. A generic wireframe gets generic feedback.

### 2. Five whys on the need

Ask why the user wants the change; answer each from repo/domain facts, not
assumptions; stop when you reach the root job (e.g. "attribution under a
controlled variable", not "a nicer table"). Write the chain down — it is
the design's evidence base and goes in the report.

### 3. Derive the design primitive

Name the smallest concept that covers the root need AND the existing use
cases. A good primitive makes new features special cases of the old ones
(e.g. "measurement point = model × config" subsumes model-vs-model and
settings-vs-settings). If two features need different primitives, say so
explicitly instead of forcing one.

### 4. Five whys on the design (skip for single-screen changes)

Ask what the UI must do that it cannot do today. Each answer becomes a
requirement the mockup must visibly satisfy (visible attribution, cheapest
iteration, explicit cost).

### 4b. Inventory before drawing

For a pattern change, `rg` every instance in the code and map each to a
DESIGN.md shape (§ 2.6 Row shapes). Every distinct shape found — including
the awkward ones (status lines, switch + options, text areas, summaries,
dividers) — is drawn in the mockup. A shape the mockup does not draw is not
approved and must not be improvised in code. Build view by view; never load
or show a half-converted view; screenshot every converted view against the
mockup before reporting.

### 5. Build the mockup artifact

One self-contained HTML file per feature: `docs/mockups/<feature>.html`.
Requirements:

- Project tokens from DESIGN.md (colors, radii, typography, layout, control
  widths § 2.15: draw inputs at their `.ctl-s/.ctl-m/.ctl-l/.ctl-xl` token width 1:1),
  in the appearance the user runs the app in (light or dark).
- Every state that matters: setup, running, reading results, iterating.
- New elements marked with dashed outlines and a "new" tag; existing
  elements untouched so the diff between now and proposed is visible.
- Realistic numbers, never lorem ipsum; no PII, hostnames, or machine paths
  (repo rule: docs stay environment-agnostic).
- Cost/effort notes where they affect the decision (run time, migration).

Open it (`open <path>`) and let the user look before discussing.

### 6. Independent review before presenting

A mockup written by its own author is self-consistent with that author's
blind spots: the author catches typos, not a contradiction between two of
their own rules or a card stack that silently breaks the window budget.
Before you show the artifact for approval, dispatch a read-only reviewer in
a fresh context (subagent tool; a review in the same context is not a
review).

Brief the reviewer with:

- goal and done-when: critique the proposed states; done when it returns a
  findings list and a verdict;
- the artifact path and which sections are new (approved sections count only
  as regressions);
- the repo rules the design must respect (window budget, class list,
  affordance conventions);
- the product requirements, one line each;
- report format: numbered findings with severity (blocker / major / minor),
  location, UX harm, and a concrete mockup fix; then APPROVE / APPROVE WITH
  FIXES / REJECT. Cap ~12 findings, lead with what is wrong.

Then triage it yourself — the reviewer is evidence, not verdict:

- verify every code-dependent claim against the code before acting on it;
- fix what would cause a wrong implementation; polish is optional; never
  forward a finding you cannot reproduce in the artifact;
- apply fixes to the same file (step 8); a REJECT means fix and re-present,
  not fork;
- tell the user which findings changed the artifact and which you declined,
  with the reason.

Skip the review for exemption-shaped changes and for single-section additions
that reuse an approved section's chrome unchanged; say in the report that
review was skipped and why.

### 7. Recommend explicitly

Give ONE recommendation with reasoning, then the alternatives as fallbacks
with their real costs. Never present a menu of options without a pick —
the user came for a decision, not a survey. State what is incremental and
what would be a rewrite.

### 8. Iterate the artifact, never fork it

Feedback → edit the same file → reopen. No `v2`, no parallel files; the
committed history of `docs/mockups/<feature>.html` is the record.

### 9. Approval gate

No SwiftUI until the mockup is approved (or the exemption applies). The
implementation plan references the approved mockup path, and every UI
commit traces to it. Committing mockups follows the repo rule: stage and
show the diff, commit only on explicit user approval.

## Fidelity contract

- Mockups follow DESIGN.md: tokens, the § 2.6 row pattern, § 2.15 control
  widths, accent/button rules. Anything DESIGN.md does not state is either a
  proposed DESIGN.md change declared in the mockup header, or a defect.
- Mockups mimic the shipped app: same appearance as the app (light/dark as
  the user runs it), 880 pt window, real card chrome, macOS-style
  pop-ups/switches/segmented controls, real text and values (sanitize
  IPs/hostnames/home paths).
- Every changed view shows BEFORE beside AFTER: a real `make screenshot`
  capture, kept out of git — `docs/mockups/shots/` is local-only and BEFORE
  images are missing on a fresh clone.
- The independent review compares every AFTER card to its screenshot (rows,
  labels, values, control kind) before the user sees it.
- Implementation matches the approved mockup pixel-close: after building,
  capture the same view and compare side by side with the mockup card;
  spacing, alignment, sizes, colours and text must match. Unavoidable
  SwiftUI deviations are listed in the report; material deviations go back
  to review.

## Handoff to implementation

Implementation is bound by the Fidelity contract above: the built view must match the approved mockup pixel-close.

When approved: the implementation plan lists, per mockup screen, the
SwiftUI files it touches and the gate that verifies it (`make verify`,
screenshot comparison against the mockup). The screenshot after rebuild
should look like the approved mockup; divergence is a bug or a new
discussion, never a silent drift.

Prose briefs flatten mockups (hatching became a flat grey, overlays
vanished). Therefore:
- Bar/verdict visuals use only classes listed in DESIGN.md § 2.14; form rows
  use the § 2.6/§ 2.15 classes (`.fr`, `.lb`, `.cap`, `.ctl-s`, `.ctl-m`,
  `.ctl-l`, `.ctl-xl`, `.sw`, `.seg`, `.rbar`, `.dot`, `.sv`). A new visual
  needs a new § 2.14 row (CSS + SwiftUI) before it is used.
- A UI brief pastes the mockup's HTML fragment for its screen verbatim and
  the matching § 2.14 rows; it never describes the look in its own words.
- Acceptance is a side-by-side: `make screenshot` of the built view next to
  a crop of the mockup screen; every visible difference is fixed or
  explicitly accepted by the user.
