# 023/001 — Parts of a control

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-28 |
| **Related** | [048 covered targets](../048-covered-targets/000-plan.md) |

## Problem

A date picker has the buttons "Previous Month", "Next Month" and "Show year
picker" in its header "Month". A deep read found and confirmed them, but `ui`
did not list them and said that they are behind another element.

In the deeper tree, the buttons are children of the header. The deep read put
them directly below the root, so they lost this parent. A hit-test on one of
them returns the button to a test client and the header to other clients. For
the check of covered elements ([048](../048-covered-targets/002-outline.md)),
the header was then another control in front of the button.

## Decision

Put a new element below its owner: the nearest control that has it in the deeper
tree. The checks for covered elements already know that a parent is not in front
of its child, so they do not change.

| Case | The element goes |
| --- | --- |
| The owner is in the normal tree | below the owner |
| The owner is also a new element | below that element |
| The owner is not in the result, for example because it has no name | below the root |
| Two controls can be the owner: same name, more than half of the area shared, and no identifier tells them apart | below the root |
| No control has the element | below the root, as before |

When the owner is not there or not clear, no other control is used. The checks
would trust it, although nobody knows that it cannot be in front.

| Other option | Why not |
| --- | --- |
| Accept each cover whose frame contains the element | A small element behind a large control has such a frame too. |
| Do not check the elements of a deep read | A control that comes in front after the deep read is missed, and `tap @N` still refuses. |
| Use the element that the hit-test of the deep read returns as the owner | It is the button itself, not the header. |

A control with such parts has children now. The outline check looks only at
elements without children, so the control stays in the outline when something
covers its centre. A tap on it is still refused.

## Simulator checks

Debug builds before and after, iPhone 17 Pro.

- **Date picker** (iOS 26.5 and 27.2; the tap also on an iPad mini with 27.2):
  the three buttons are listed after "Month", and a tap by number works. The
  numbers after them go up by three.
- **Other pages:** 22 more pages of the playground on iOS 27.2 and 6 of them on
  iOS 26.5, with `--deep-read auto` and `on`. The text and the JSON entries are
  the same as before. The deep read adds elements on six of the pages.
- **Still left out and refused:** a grid cell behind a tab bar (iPhone), rows
  that a sheet cuts off and a field behind an input suggestion (iPad mini).
