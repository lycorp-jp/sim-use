# 048 — Targets behind another control

| | |
| --- | --- |
| **Status** | Step 1 merged; step 2 implemented, in review |
| **Anchor date** | 2026-12-25 |

## Background

On iOS 26 and later, content scrolls behind the floating tab bar. The outline
lists such a row with its full frame, and its centre can be on a tab. In a real
app, `tap @N` on a search result opened another tab and reported success. The
same occurred for a text field behind the input suggestions on an iPad.

The check of a numbered target ([017](../017-alias-verification/000-plan.md))
did a hit-test at the centre and got the tab. It read that as "the target
moved", did a full read, found the target at the same place, and let the tap go.
The answer of the hit-test was lost.

## Design

1. **Before a numbered tap.** Keep the answer of the hit-test. If the full read
   shows that this tap goes to the same point, and another control gets the
   touch there, refuse and name that control. No request is added.
2. **In the read.** Do not list an element whose centre another control covers.
   This also helps `--label`, `#<id>` and `scroll --until`. It is a separate
   change and extends [031](../031-cut-off-elements/000-plan.md).

The control that gets the touch is not in front of the target when:

- it contains the target, such as the cell of a text;
- it has the same name as the target;
- it is a descendant of the target, or its whole group is inside the frame of
  the target. Then the tap is sent, and an advisory names the inner control.

The group is the outermost ancestor of the control that does not contain the
target. A large grid cell can contain one tab of a tab bar, but not the bar.

## Decisions

| Date | Decision | Reason |
| --- | --- | --- |
| 2026-12-25 | Refuse only numbered targets in step 1. | `--label` and `#<id>` do no hit-test. One more request for each such tap costs more than it gives when step 2 follows. |
| 2026-12-25 | Tap and add a note when the control is inside the target. | A button in a row is normal, and the caller can still want the row. |
| 2026-12-26 | Let the tap go when the tree does not have exactly one match for the hit. | Without its place in the tree, nothing proves that the control is in front. |

## Known limits

- A target with an activation point outside its centre, or one of several
  controls with the same name, gets no hit-test and so no check.
- A floating button with no group, fully inside a large card, looks like a
  button of that card. The tap is sent with the note.
- Text or a plain group in front of the target is not seen as a cover. The
  contact details behind the open sidebar of Contacts on an iPad stay listed.
- `ios batch` says "No accessibility element matched" for a covered element.
- The read checks at most eight elements, and none on a screen with a web page.
- Android has no hit-test in this path and does not have this check.

## Amendments

- [Step 1: numbered taps](001-numbered-taps.md)
- [Step 2: the outline](002-outline.md)
