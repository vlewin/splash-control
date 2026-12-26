---
name: "Splash Control Design System"
version: "1.3.0"
description: "Design tokens and visual identity spec for Splash Control. The tables below are the source of truth for values; §1 states the principles that aren't expressible as a token. If code disagrees with this file, the code is wrong — fix it or fix this."
colors:
  primary: "#0A84FF"              # macOS System Blue (interactive accent, chart primary)
  primary-hover: "#0071E3"
  secondary: "#5E5CE6"            # macOS System Purple (starting/restarting, prefill accent)
  success: "#30D158"              # macOS System Green (decoding, healthy, benchmark winner)
  warning: "#FF9F0A"              # macOS System Orange (queued, budget capped, memory pressure)
  danger: "#FF453A"               # macOS System Red (error, stopped, failed)
  surface: "#17212B dark / windowBackgroundColor light"    # base window background
  surface-card: "#1E2D3B dark / .background.secondary light"  # container card
  surface-tile: "Color.primary.opacity(0.04)"  # inner stat tile / table row
  surface-control: "Color.primary.opacity(0.10)" # interactive chips and menus: must read as clickable
  border-subtle: "Color.primary.opacity(0.06)" # card and tile strokes
  text-primary: "primary"         # primary text / headline ink
  text-secondary: "secondary"     # secondary labels and subtitles
  text-tertiary: "tertiary"       # captions, footnotes, units
typography:
  heroValue:
    fontFamily: "system(design: .rounded)"
    fontSize: 40pt
    fontWeight: "bold"
    monospacedDigit: true
  title:      { fontSize: 15pt, fontWeight: "semibold" }
  cardTitle:  { fontSize: 13pt, fontWeight: "semibold" }
  sectionHeader:
    fontSize: 10pt
    fontWeight: "bold"
    textTransform: "uppercase"
    letterSpacing: "0.05em"
  tableHeader:
    fontSize: 10pt
    fontWeight: "bold"
    textTransform: "uppercase"
    letterSpacing: "0.04em"
  tableCellMono:
    fontFamily: "system(design: .monospaced)"
    fontSize: 12pt
    fontWeight: "medium"
    monospacedDigit: true
  body:        { fontSize: 13pt, fontWeight: "regular" }   # SF Pro Text
  chip:        { fontSize: 12pt, fontWeight: "regular" }   # SF Pro Text, never monospaced
  chipBadge:   { fontSize: 10pt, fontWeight: "bold", monospacedDigit: true }
  caption:     { fontSize: 11pt, fontWeight: "regular" }
  captionMono: { fontFamily: "system(design: .monospaced)", fontSize: 10pt }
rounded:
  xs: 3px     # benchmark bar caps
  sm: 4px     # badges, tags, status pills
  md: 8px     # inner stat tiles, text fields, code blocks
  lg: 12px    # container cards
  pill: 9999px  # filter capsules, circular badges
layout:
  windowMinWidth: 760pt
  windowMinHeight: 380pt   # AppDelegate: the shortest tab must still fit
  outerMargin: 16pt
  cardPadding: 16pt
  innerTilePadding: 10pt
  gapLg: 16pt   # between container cards
  gapMd: 12pt   # between related control groups
  gapSm: 8pt    # between rows
  gapXs: 4pt
---

# Splash Control — design system

Visual identity spec for **Splash Control**, a macOS menu-bar controller and
dashboard. Platform floor is the runtime's own: **macOS 26.4+ on Apple M3+**.

**The YAML tables above are the lookup.** Sections 1–2 state only what a token
cannot: the rules and the reasoning. Do not restate a token's value in prose —
that is how this file drifted out of sync with the code three times.

## 1. Principles

1. **Clarity over decoration.** Dense tabular telemetry, zero ambiguity. No
   ornamental colour, shadow, or gradient.
2. **Hierarchy, four levels deep:** window navigation → view sub-navigation →
   container cards → inner tiles and table rows. Each level is visually distinct;
   a level may not borrow another's treatment.
3. **Steady hue carries state; motion carries work.** Colour is the primary
   channel and must stay distinguishable **without** the blink. If two states
   differ only by blinking, one of them is wrong. The tray dot's own rules live
   in ARCHITECTURE.md § 3 and are not restated here.
4. **Depth by surface layering, never shadow.** Window background → card
   (radius `lg`, hairline border) → tile/row (radius `md`, no border). Dark
   pins `surface` and `surface-card` to fixed navy, because macOS tints the
   system window background with the desktop image in dark mode and that read
   brown here.
5. **Numbers align.** Any figure in a table or that changes over time uses
   monospaced digits and a pinned width, so nothing jitters between updates.
   **Monospace is for numbers only** — model names, labels, chips and captions
   that hold words use SF Pro Text (`body`, `chip`, `caption`).
6. **Contrast carries hierarchy.** Text the user must read or act on uses
   `text-primary`/`text-secondary`; `text-tertiary` is for units, hints and
   placeholders only. Interactive surfaces use `surface-control`, never the
   near-invisible `surface-tile`.
7. **An approved mockup is the visual spec.** `docs/mockups/*.html` uses these
   tokens; when a mockup needs a value this file lacks, add the token here
   first, then build. A shipped screen that differs from its approved mockup
   is a bug.

## 2. Rules

### 2.1 Nested sub-navigation

When one tab holds genuinely distinct domains (Settings sections; server
telemetry vs. synthetic benchmarking in Statistics), **do not** stack them in
one endless scroll. Use a segmented `Picker`:

- centered at the top of the view body, directly under the toolbar
- constrained: `maxWidth` 320 for 2 tabs, up to 480 for 4. Never full-ultrawide.
- 8 pt above and 8 pt below as seen on screen: the space above comes from the
  toolbar's own 8 pt, so the bar sets only the bottom (`.padding(.bottom, 8)`)
  and no parent adds top padding
- Title Case labels; mutually exclusive bodies via `switch subTab`
- view-specific actions (`Reset`, `Run benchmark`) stay in their sub-tab's header
- the user's selected sub-tab persists

### 2.2 Container cards

Radius `lg`, `surface-card`, hairline `border-subtle` stroke. Title is
an uppercase bold section header. Every view file carries its own copy of the
~12-line `cardChrome`/`card`/`twoUp` block rather than sharing one helper —
extracting it would be a cross-cutting refactor of eight call sites for no
behaviour change.

### 2.3 Data tables

Uppercase concise headers. Numbers right-aligned, metric labels left-aligned.
Comparative metrics (`AVG`) get primary ink or bolder weight; secondary extremes
(`MIN`, `MAX`) get standard weight. **Never a bare unlabelled number, and never
a column width that drifts between rows.**

### 2.4 Chips

Two kinds; never mix their treatments.

**Condition chips** — read-only tags for model and hardware config
(`ctx 128K`, `mem 52G`, `disk 10G`): `border-subtle` fill, radius `sm`,
6 pt × 2 pt padding, `caption` type. Always `.lineLimit(1)`.

**Live header** — line 1 holds the model name and the engine status, the only
coloured pill. Line 2 holds condition chips with a `text-secondary` label and a
`text-primary` value, in this order: Adapter, GPU, Power, Heat, Chip, Requests.
- A chip that needs attention is `warning` on a 15 % `warning` fill, label and
  value: a saved adapter that differs from the running one
  (`qwen4-pi → qwen4-opencode after restart`), heat, timed-out requests.
- Adapter always shows; without one it reads `None` in `text-secondary`. GPU
  shows below 100 %, Heat only when elevated.
- Server not running: only Adapter and GPU, with the values of the next start.

**Metrics header** — the same chips for the options the running server uses:
Adapter, Thinking, KV cache, Context, Parallel, GPU, Power. GPU is the live limit
from `/status`. No Heat chip here: the Heat tile (§ 2.10) shows it. Never a saved
value that is not running yet. Too narrow: a second row from GPU on, or from
Power when GPU is hidden. A changed option draws a dashed line with its
text (`Adapter None → qwen4-pi`) in every chart.

**Selection chips** — interactive items the user adds, orders, edits or
removes (benchmark models, configs, variants):
- `surface-control` fill, radius `md`, 10 pt × 6 pt padding, `chip` type,
  `text-primary` ink, `.lineLimit(1)` with middle truncation for long names.
- 1 pt stroke tinted with the axis colour at ~50 % (models `success`,
  configs/variants `secondary`); a baseline/fixed chip uses `border-subtle`.
- Leading order badge: 16 × 16 pt, radius `sm`, filled with the axis colour,
  `chipBadge` type; the baseline badge reads "B" on `text-tertiary`.
- Trailing × in `text-tertiary`; removes from the current selection only. A chip
  that stands for more than itself carries no ×: the benchmark model chip
  leaves removal to its row, whose trailing × sits outside the chips and turns
  `danger` while the row is hovered; the row draws a 1 pt `primary` ring on
  hover.
- Changed values inside a chip use `warning` semibold; held values
  `text-tertiary`.
- The add affordance is a chip of the same size with a dashed `border-subtle`
  stroke and `text-secondary` label ("+ add model", "+ variant"). Its menu
  only adds; edit and delete live in the chip's own popover, never in the
  add menu.

### 2.5 Header actions & title menus

The view hero element (e.g. active model name in Live) serves as both the title
and the switcher:
- **Native borderless title menu**: Use `Menu` with `.menuStyle(.borderlessButton)`
  and `.menuIndicator(.visible)` so the title retains `title3.weight(.semibold)`
  hierarchy while gaining a native system dropdown chevron.
- **Ghost action buttons**: Accompanying secondary actions (e.g. copy full model ID)
  sit immediately adjacent (`gapSm`), styled with `.buttonStyle(.plain)` and a
  18×18 pt bounding frame.
- **Ephemeral feedback**: On clipboard copy, swap the icon to a green `checkmark`
  for 1.5 s before reverting to `doc.on.doc`.
- **Prominent (accent-filled) buttons**: label and icon are **white**, never
  `.primary` — black on the accent fill fails contrast. `ZoomButtonStyle(prominent:)`
  sets it; a label must not override `foregroundStyle`.

### 2.6 Form row rhythm & validation states

Form cards follow the approved two-column row pattern (drawn in
`docs/mockups/form-layout.html`):
- **Fixed 200 pt label column + 12 pt gap**: the label is 13 pt semibold
  `text-primary` and wraps to a second line — never truncated.
- **Controls are leading-aligned** at the control-column start, each at its
  § 2.15 width token. Nothing sits beside or below a control right-aligned.
- **Caption on its own line under the row**, starting at the control column,
  11 pt `text-secondary`. Prefer ONE line: the status (e.g. "fits in RAM",
  "6.4 KB/token") joins the explanation inline with " · ", status first
  (`fits in RAM · Window: 262144 tokens`). Write captions short enough to fit
  one line; wrapping to the card edge is the fallback, never a second stacked
  line. Only a warning (orange ⚠) / error (red) gets its own line under it.
- **Rhythm**: 24 pt control line, caption 2 pt below it, 10 pt between rows.
  No empty caption slot: a row without a caption is label + control only.
  Every settings row has a caption that does not appear or disappear with the
  value (e.g. Adapter None → "Run with the model's own weights"), so rows never
  jump. Hairline dividers group rows.
- **Buttons**: row-attached buttons (folder picker, copy, generate) sit 8 pt
  right of their control; card actions (Run, Open folder, Copy Command,
  Check for Updates, Reveal in Finder) are trailing-aligned in the card's
  title row or last row.
- **Multiline text areas** span the control column only, to the card edge.
- **Segmented controls** sit in the control column, width = content (all
  segments equal to the widest), labels never wrap, maximum = the control
  column; if they would not fit, use a pop-up select instead.
- **Row shapes** — every form row is exactly one of these; a new shape
  needs a mockup + DESIGN.md entry + lint before code:

  | # | Shape | Layout |
  |---|---|---|
  | 1 | Plain | label · control · one-line caption |
  | 2 | Status | as 1; status joins the caption inline, first (`fits in RAM · …`) |
  | 3 | Warning / error | as 1; ⚠ / ✕ line under the caption |
  | 4 | Choice | one segmented control or pop-up; no switch that only enables a choice below it |
  | 5 | Text area | label · area spanning the control column · caption under |
  | 6 | Read-only value | value text leading in the control slot (no right shift) |
  | 7 | Control + button | row-attached button 8 pt right of the control |
  | 8 | Card summary | bar, presets, verdict: full card width above the rows, hairline below |
  | 9 | Card action | trailing in the title row or last row |
  | 10 | Divider | hairline between row groups and after a card summary |
  | 11 | Restart bar | sticky warning bar above the Settings cards while saved flags differ from running argv (details below) |

  **Row shape 11 — Restart bar.** One sticky warning bar above the Settings
  cards, every sub-tab, only while saved server flags differ from the running
  argv: "⚠ N changes need a restart — <labels>" + Discard + Restart Server
  (⌘R); changed rows get an orange dot after the label and a
  "Running: <value> · " caption prefix (docs/mockups/restart-bar.html); rows
  match changes by the flag they write, never by row title; a Model
  pick in Settings is a pending change too (Discard restores the running model
  + its profile; tray/Live switch immediately); while loading the buttons
  are hidden, showing spinner + "Starting… loading <model>" on a first start
  and "Restarting… loading <model>" on a restart; while a Coding run
  holds its LoRA override the buttons are hidden too, "⚠ Coding run active ·
  changes apply after it ends". The Port field is not a pending change: the
  app's poll follows the port field immediately, so the running server stops
  answering before the bar could report the difference.

  The control slot holds one control (plus shape-7 button) — never a stacked
  block; the label centres on the control line.
- **Scope**: every form card — Settings (all sub-tabs), Statistics → Coding
  run setup, Info (Updates, Runtime environment). Dashboards and lists
  (Live, Metrics, Logs, Clients, Benchmark, Model History) are out of scope.
- **Validation feedback**: Valid states use calm secondary/tertiary text (e.g.
  `"64K window"`, `"Auto (58G)"`). Reserved amber warning badges (`⚠️`) are used
  strictly for invalid values or port collisions. Never use loud green checkmarks
  for standard valid inputs.
- **Inline placeholders**: Unset values display their computed default via inline
  placeholders (`Auto (58G)`, `10m (Default)`, `0 (Off)`, `8000`).
- **Sub-tab height**: sub-tabs should fit the window; the caption-under-row
  pattern makes Memory and Network taller — they may scroll, a documented
  exception alongside the Coding tab (§ 2.9).

### 2.7 Telemetry charts (Bars vs lines)

- **Discrete batch rates** (decode throughput, tok/s) use bucketed grouped bar
  charts, never continuous lines. Lines deceptively interpolate between isolated
  bursts and idle pauses, rendering artificial hanging slopes.
- **Same bars at every chart width**: a half-width bar chart doubles its bucket (20 s
  instead of 10 s at 15 min), so bar width and gaps match the full-width chart.
- **Parts of one total are stacked, never grouped**: decode throughput stacks
  "from draft" (orange, bottom) and "from model" (light orange, top); the height
  is the total, which the legend names. Independent series are never stacked.
- **Heat level is a background band** (13 % fill, word at the top left of the
  band) in the temperature chart, never a line of its own.
- **The GPU limit is a dashed secondary line**, hidden while it is 100 %.
- **The model GPU line is a trailing 10 s mean**, one average for line, legend
  and scrub alike, and the title names it; the limit and fan lines stay raw.
- **Marker badges reserve 22 pt below the plot**, only while a marker lies in
  the visible x domain; the chart frame height never changes, so the axis stays.
- **Metrics page order**: heat tiles; decode at full width; temperature | GPU and
  fans; prefill | KV context cache. One marker line runs through all charts, its
  text stands only in the first. Sketch: `docs/mockups/metrics-heat.html`.
- **Zero-overlap geometry**: Never rely on continuous date `position(by:)` with
  fixed widths. Multi-series temporal bars must use deterministic sub-bucket time
  offsets (`barDate`), with intra-group spacing narrower than inter-group spacing
  (~1:3 ratio) and proportional bar widths (`slotWidth * 0.38`).

### 2.8 Optical vertical alignment

Icons paired with single-line text or buttons (e.g. credits cards, header chips)
must be optically centered on the text midline:
- Use `HStack(spacing:)` with default vertical `.center` alignment.
- Never set `alignment: .top` on rows where action buttons or icon frames exceed
  text line height (which forces icons to hang below the text baseline).

### 2.9 Dynamic window auto-fitting

The dashboard window sizes directly to the rendered content of the active tab:
- **Preference-driven measurement**: Views report their laid-out height inside
  their `ScrollView` using `.reportContentHeight(source)` via `ContentHeightKey`.
- **Window floor**: The container enforces a minimum height (`windowMinHeight: 380pt`)
  matching the shortest tab, preventing jarring layout collapses during switches.
- **Console exception**: `LogsView` is the sole view that never reports content
  height; it maintains a fixed viewport height so the window does not jitter or
  grow uncontrollably as new console lines stream in.
- **Fill Screen exception**: with the tray's checkable *Fill Screen* mode on
  (Zoom submenu; a persisted mode, never a sixth zoom step), the window frame
  is the screen's visible frame and the auto-fit rule above is bypassed
  entirely — tab switches and content reports do not resize it, and zoom steps
  change only the type size. The mode owns the frame: AppKit's clamp of the
  window down to a dropping content floor snaps straight back. A manual drag
  may grow the window past the frame and keeps it until the next zoom pick or
  relaunch re-asserts it; leaving the mode restores content-hugging sizing at
  the current width rule.
- **Coding tab exception**: `CodingBenchView` (Statistics ▸ Coding) may exceed
  the § 2.6 sub-tab height target once the saved-runs card is shown; it still
  reports its laid-out height and the window auto-fits, clamping to the screen
  like every other tab. The results table caps at five rows so the view cannot
  grow with trial count. Measured at 100 % zoom (880 pt wide): setup alone
  525 pt content / 577 pt frame, setup + saved runs 694 / 746, viewing a saved
  run 672 / 724. On a screen shorter than the fitted frame the window clamps
  and the tab's ScrollView scrolls. Harbor is the coding-benchmark harness
  that runs Terminal-Bench tasks in Docker against the serving model.
- **Settings Memory/Network exception**: the Settings Memory and Network
  sub-tabs may exceed the § 2.6 sub-tab height target because the
  caption-under-row pattern makes them taller; they may scroll, and
  `SettingsView` still reports their laid-out height so the window auto-fits
  and clamps to the screen like every other tab.

### 2.10 Stat tile action slots

When a telemetry tile offers a secondary manual maintenance action (e.g. SSD tier
cache reset):
- Place the button in the top-right corner of the tile, mirroring any alert icon.
- Style as a subtle 16×16 pt ghost icon button (`.buttonStyle(.plain)`).
- Destructive operations (cache wipes, resets) must always present an AppKit
  confirmation dialog before proceeding.

**Heat tiles** (Metrics) — four in one row: Heat, Chip temperature, Fans, Power
use. Small secondary title, 17 pt semibold value, small secondary detail line.
Heat shows a coloured word, "level N of 4" and a four-step bar. Colours: Normal
`success`, Moderate `heatModerate`, Heavy `warning`, Trapping and Sleeping
`danger`. `heatModerate` is `#ffd60a` in dark and `#a87900` in light mode, the
only yellow in the app. Fans at 0 rpm read "Off". No sensor value: "–" and
"Not available", never 0.

### 2.11 Layout safety rules

1. **True centring via equal wings.** Never flank a centre control with
   `Spacer() … Spacer()` when the two side buttons differ in width — that
   offsets the centre by half the width difference. Use three columns:

   ```swift
   HStack(spacing: 0) {
       leftButton.frame(maxWidth: .infinity, alignment: .leading)
       centreControl.fixedSize()                    // rigid, never flexible
       rightButton.frame(maxWidth: .infinity, alignment: .trailing)
   }
   ```

   The rigid centre is equally load-bearing: as a flexible member it was
   offered 2.67 pt after a rigid sibling took the space, and SwiftUI wrapped
   the label one character per line.

2. **Single-line constraints are mandatory.** Any label, value or badge inside
   a fixed-width frame, table cell or capsule gets `.lineLimit(1)` and/or
   `.fixedSize()`.

3. **Permanent containers for anything that anchors a row.** Never put `if let`
   around a badge or control that establishes a baseline — the row jumps when
   the state goes nil. Keep the container, pin its width, render fallback text
   (`"No benchmark recorded for 64K context"`).

4. **Never bind a `Picker` to a nullable or out-of-range selection.** macOS
   draws an empty grey box. Use a `Menu` of buttons, or an explicit sentinel
   tag.

### 2.12 Preset cards
One layout for every preset card (Hardware, Model). Rows, in order, each always
rendered and each `.lineLimit(1)`:

1. **Title row**: icon · title · right slot (`ACTIVE` capsule, else the
   tagline or the `est.`/`measured` tag).
2. **Spec row**: monospaced, secondary ink; the flags or values the preset
   writes.
3. **Gain row**: `+ …` in success colour.
4. **Cost row**: `− …` in warning colour.
5. **Fit row**: secondary ink when the preset fits; warning or danger only when
   it does not. No green checkmark.

An unavailable preset keeps every row: 50% opacity, `—` in empty rows, the
reason in the fit row and its tooltip. Cards in one group have equal width;
height is equal because the rows are equal, never because of a fixed frame.
Positive before negative, always.

### 2.13 Memory budget bar
One horizontal bar is both the readout and the control for `--max-memory`.

- **Scale**: this Mac's physical RAM, 0 at the left. Never a fixed GiB range.
- **Segments**, in order, labelled inside, never above or below: model floor
  (secondary ink) · KV (accent) · free (tile) · GPU cap (hatched, unusable).
  A label that does not fit is dropped, never truncated.
- **One handle**, between KV and free. The model segment and the GPU cap are
  hard stops; the handle never enters them.
- **Snap points** generated from RAM (4–7 steps, start at the GPU cap, stop at
  half of RAM); a snap that cuts into a hard stop is dimmed. Arrow keys move
  1 GiB; `accessibilityAdjustableAction` does the same for VoiceOver.
- **Result line** under the bar: `Max Memory NNG · keep free NN GiB`. A typed
  value wins and is marked `Custom`; Reset returns to the nearest snap.
- **Colour**: neutral by default. Warning only when the model's preset no
  longer fits; a model that cannot fit at all fills the bar in danger tint
  with no handle.
- **Source**: measured `memory_plan` values once the model has loaded, tagged
  `est.` before.

### 2.14 Visual tokens for bars and verdicts
Mockup CSS classes map one to one to this SwiftUI. Agents copy the SwiftUI
column; they never re-derive a look from prose.

| Mockup class | Meaning | SwiftUI |
|---|---|---|
| `.rb` | bar track | `RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06))`, height 34, segments in an `HStack(spacing: 0)` clipped to it |
| `.m` | model floor | `Color.primary.opacity(0.18)`, label `.primary` |
| `.k` (room) | KV room | `Color.accentColor.opacity(0.25)` |
| `.k` fill | KV demand inside room | overlay `Color.accentColor.opacity(0.6)`, width = demand / room, leading |
| `.f` | free for macOS | `Color.green.opacity(0.35)`, label `.primary` |
| `.c` | GPU limit (free, not GPU-usable) | green 0.35 fill + `HatchPattern(color: .primary.opacity(0.18))`, label `.secondary` |
| `.legend` | colour key under the snap row | `HStack(spacing: 14)`; 8×8 radius-2 swatch per segment (same fills; swatches use the segment fills; GPU limit hatched) + `f(size: 10.5)` `.secondary` "name value"; values come from the same parts() as the bar |
| spill strip | KV past the budget | 10 pt bar under the track starting at the handle, `HatchPattern(color: .orange.opacity(0.5))`, caption `↳ N GiB spills to SSD` in `.orange` |
| `.handle` | budget handle | `RoundedRectangle(cornerRadius: 3)` 6×42, `.white` fill, `.stroke(Color.accentColor, lineWidth: 2)`, shadow radius 2 |
| `.card-h .family` | header trailing slot | same `HStack` as the uppercase title, `Spacer()`, then `.caption` text: bold name + secondary detail |
| verdict box | one-line outcome | `RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03))`, padding 8/10, `Verdict:` secondary + outcome bold in success / warning / danger |
| `.sval` | value chip | monospaced 12, `Color.primary.opacity(0.08)` capsule-rect radius 6 |

`HatchPattern` is one shared `Shape`/`Canvas` drawing 45° stripes, 4 pt on /
4 pt off; never a flat fill standing in for a hatch. Labels sit inside their
segment (§ 2.13); a segment under 60 pt drops its label.

### 2.15 Control widths
Form controls in Settings and Statistics setup cards never take an ad-hoc
pixel width. `ControlWidth` (Sources/SplashControl/ControlWidth.swift) pins
each control to the token matching its content, leading-aligned at the
control column so left edges form one column.

| Token | pt | Use |
|---|---|---|
| `.s` | 80 | short values ≤ ~6 chars: 48G, 30m, port, counts (a numeric field with a Stepper uses `.s` for the field, Stepper beside it) |
| `.m` | 140 | selects whose options are all short |
| `.l` | 220 | selects with long options (INT8 (Compact, Default)) |
| `.xl` | 320 | paths, model ids, hosts, env values |

Rules: each control takes the token for its content (widths differ by token;
only the left edges align); selects whose options are long ids use `.l` or
`.xl`; text fields use `.s` for counts and `.xl` for paths; every control is
leading-aligned; never write a raw `.frame(width: N * uiScale)` — use
`.controlWidth`. Mockups draw every control at its token width 1:1 in the
880 pt window: `.ctl-s` 80 px, `.ctl-m` 140 px, `.ctl-l` 220 px, `.ctl-xl`
320 px.

Input states — every text input, select and text area shows the same ring:

| State | Ring |
|---|---|
| idle | `.separator` hairline |
| hover | accent 50 %, 1 pt |
| focused | accent, 2 pt inset (`strokeBorder`, no layout shift) |

Applies to `.zoomField()` (text fields and `SelectField`) and to the literal
text areas (`EditorChrome`). Animated `easeOut` 0.12 s; no border at rest.

### 2.16 Ask panel
A side panel to the right of the tab, 320 pt wide, 16 pt padding, `Divider`
between tab and panel. Title "Ask" in `.title3` semibold; new question
(`square.and.pencil`) and close (`xmark`) at the right.

| Element | Look |
|---|---|
| toolbar button | `questionmark.bubble` at the right end of the window toolbar, tooltip "Ask", accent colour while the panel is open; the window grows by the panel width, on a small screen the tab gives way |
| ready question | row, `.callout`, `Color.primary` 10 %, radius 8, chevron |
| asked question | right-aligned, `Color.accentColor` 18 %, radius 8 |
| answer card | § 2.2 card: main sentence semibold, `Divider`, NUMBERS USED rows (label secondary, value `monospacedDigit`) |
| explanation | same card below a `Divider`, header EXPLANATION, note "Written by your local model. It can be wrong." |
| ~~text field~~ | deferred: not in the first version. When it comes: bottom of the panel, `Color.primary` 6 %, radius 8, hairline; send `arrow.up.circle.fill`, disabled while an answer is written; Stop is a button beside the "Working…" line |
| notes | icon + semibold title + secondary text; orange only for a failed answer |

The app writes the main sentence and the numbers; the model only adds the
explanation. A stopped server never hides the ready answers, and shows Start
Server as a plain button. Placeholder and idle send icon: `.tertiary`.

## 3. Do / Don't

**Do** — separate disparate workflows with nested tabs; use uppercase bold
section headers at secondary contrast; pin sub-tab state; keep the four
hierarchy levels visually distinct; mid-align paired icons; use grouped bars for
discontinuous throughput; auto-fit window to measured content height.

**Don't** — stack unrelated full-page forms into one scroll view; stretch a
segmented picker across the window; use bare numbers; add coloured borders at rest (hover/focus rings per §2.15 are the exception) or
heavy shadows; show loud green checkmarks for normal inputs; hardcode arbitrary
window heights when content can be measured; let a view grow past ~600 lines of
new UI (split it).

## 4. Verification

Capture with `./Scripts/screenshot.sh <png> <tab>` and look at the image.

The script is window-targeted (`screencapture -l <windowid>`), so it frames the
window only and survives the window moving, a second display, and non-native
scaling. Passing a tab writes the `dashboard_tab` default, reloads the UI so
the window opens on that tab, and settles the resize animation before
capturing; omitting the tab captures the current window as-is and fails if the
dashboard was never opened.

When the screen has an approved mockup (`docs/mockups/`), compare the capture
side by side with the same mockup state and list every visible difference
(type, colour, radius, spacing, order, copy). Each difference is fixed or
explicitly accepted by the user — "passes the gates" is not "matches".

Inspect the PNG with your image-viewing tool. A capture settles **appearance**
only — layout, clipping, heights, spacing at small widths. Do not measure
pixels:

- Never blind-coordinate clicks (`osascript … click at {x, y}`). They land in
  whatever window happens to be at those coordinates — this has typed into an
  unrelated application's input field before.
- Never probe `size of window`, `scroll area`, `scroll bar` or the AX
  hierarchy to *measure layout*. Those fail with AppleScript type errors
  (`-1700`) and unreadable indices (`-1719`) under AppKit/SwiftUI hosting, and
  burn execution cycles.
- If the construction is mathematically sound and the capture looks clean,
  accept it. Captures are smoke tests for human inspection, not measurements.

### State is proved through System Events, not pixels

Whether a field holds the text that was typed, whether that text reached the
config file, whether a menu item's key equivalent routes to the focused editor,
whether a click switched tab — no PNG can contain any of it. Assert those with
`osascript` against the bundle in `dist/`, and cite the observed value plus the
file or pasteboard it landed in. Three traps, each of which makes a working app
look broken:

- `activate` the bundle id before sending keystrokes. Otherwise they go to
  whatever is frontmost and fail silently — the field looks dead, the test is
  wrong.
- SwiftUI exposes empty `title`/`description`/`help` on toolbar controls.
  Address them by index (`radio button 5`), not by name.
- Collapsed disclosures hide their children from the tree. Expand first, or the
  control does not exist yet.

### Agent tooling

- `make snap-view SNAP=<case> [DARK=1]` renders one view case offscreen and
  exits (`/tmp/snap-<case>.png`) — for component spikes only; never write a
  standalone test app for it.
- Snapshot tests run inside `make test` (`Tests/Snapshots/`, 0.5 % tolerance,
  skipped on CI/OS mismatch, `SNAPSHOT_RECORD=1` re-records). Offscreen
  snapshot diffs are allowed; pixel-measuring live screenshots still is not.
- `make screenshot VIEW=settings SUB=<tab> CARD=<slug>` crops the capture to
  one `card()`-based Settings card: the app reports its own card frames while
  the `card_frames_debug` default is true, and the script crops with `sips`,
  so compare one card to one mockup fragment. The Memory budget bar
  (MemoryBudgetBar.swift) is not a `card()` — `CARD=` does not cover it.
- `make ax-check` proves System Events may drive the app (0 ok · 2
  Accessibility denied · 3 app not running). `SUB=`/`STATE=` runs it first and
  exits 4 on a failed navigation. `STATE=lora-menu|model-menu|lora-catalog`
  opens the named state by element name/role only (never coordinates),
  captures the menu/sheet's own window, then presses Escape. Pair `STATE=` with
  the tab that shows the element (e.g. `VIEW=settings`).