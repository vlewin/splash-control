---
name: ui-mockup
description: How to make a picture of a visible change and get the user's approval before any code. Read before drawing, showing, briefing, approving or coding anything the user can see.
---

# UI mockup

Shared skill, version 1 (2026-12-23). The user approves a picture before code is written. Colours,
sizes and appearance stand in the project's design file (`DESIGN.md`), the commands and the path to
that file in `.agents/project.md`, "Mockups".

## 1. Is a picture needed?
Yes for a new page, a rework, or a real choice between designs. No for a small change with one
obvious result (icon, colour, text, order, spacing): build it; the owner looks at the installed app.

## 2. Think before drawing
1. Read the touched code, the design file and the task.
2. Ask why until you reach the real need. Choose the smallest design that meets it.
3. Find every place that uses the same pattern. A shape you do not show is not approved and must
   not be invented in code.
4. Real labels and believable values. No private data, host names or machine paths.
5. Show only controls that will work.
6. Charts, meters or number tiles: read `charts.md` in this folder first.

## 3. Choose the kind of picture

| What changes | Picture |
|---|---|
| A menu | the whole menu, drawn by the menu script |
| A window: rows or panes move, appear or disappear, or a new view | the real view with sample data, rendered off screen from a throwaway branch |
| A small thing on a layout that stays: colour, copy, one icon | a real screenshot plus the change, or the rendered view |

- Show BEFORE beside AFTER, every state that changes, in each appearance the app has.
- BEFORE must match the app as it is now.
- Never cut a screenshot into pieces and move them. Never redraw a window by hand.
- A throwaway branch is a picture, not the implementation. Never merge it.

## 4. Check it yourself
Open the picture with your read tool. A script's PASS is not enough. Look for overlaps, cut text,
alignment, wrong icons, missing states, and every difference to the app you did not intend. Fix
them first. If you cannot view images, hand it to someone who can.

New pane, new view or rework: before the user sees it, a fresh reviewer (skill `fresh-review`, lens
`ui`) compares task, design file and picture.

## 5. Show it
- In the chat if it is small, else in the user's browser or viewer.
- Give **one** recommendation with the reason. Alternatives only as a fallback, with their cost.
- Name what is new, and what the picture cannot prove. A drawn menu does not prove colours: macOS
  dims disabled items.

## 6. Approval
- Ask only about what was shown. No code and no brief before the yes. Quote it on the task.
- Corrections go into the same file. No second version beside it.
- A new visual gets its row in the design file after approval and before code.
- The brief contains the picture and its source (menu list, view code or HTML) word for word, never
  a description in your own words.

## 7. After the build
Take the same view of the built app at the same size and look at the pair yourself. Fix every
difference, or let the user accept it, before the merge.
