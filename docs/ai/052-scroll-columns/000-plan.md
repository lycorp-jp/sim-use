# 052 — Scroll the right pane of a wide page

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-26 |
| **Related** | [034 Scroll to a visible element](../034-scroll-until/000-plan.md) |

## Background

An iPad or an open iPhone Duo can show two panes side by side. `scroll --until`
could swipe the pane that does not have the target. With a grid of symbols on
the left and an open detail on the right, it swiped the detail three times and
said "Reached the end of the list". The grid did not move, and it had the
target. The caller then believes that the target does not exist.

iOS does not say where a page scrolls. Without a container the engine used the
bounds of the one list that the outline found, or the whole screen:

- `ListDetector` finds only lists with one cell in a row. A grid is not a list,
  so the swipe went to the centre of the screen, which is in the other pane.
- When only one pane has a list, the engine never looked at the other pane.

## Design

[ScrollColumns](../../../Sources/SimUseCore/ScrollColumns.swift) puts the
elements that overlap horizontally into one column. Elements above or below all
the repeating content do not count, because a tab bar or a title can span both
panes. A column repeats when it has a list, a grid (cells of one size, two or
more in two or more rows) or a stack of three or more controls of one width.

| Columns | Result |
| --- | --- |
| One, or none that repeats | As before |
| Side by side, one repeats, without a list | Swipe that column |
| Side by side, one repeats, with one list | Swipe and search only that list, as before |
| Side by side, one repeats, with more than one list | `scroll_region` error, as before: the pane is clear, but not the list |
| Side by side, two or more repeat | `scroll_region` error with an `--in` for each, no swipe |

- When a column without a list is chosen, or when the area is an error, a target
  that is already visible in any pane is returned with zero scrolls. With one
  list, a target outside it does not count, as in
  [034/002](../034-scroll-until/002-visible-target.md).
- The column is chosen on the first screen and kept. A later screen can show too
  few rows to find it again.
- A column narrower than 120 points that does not repeat is a part of the rows
  beside it, such as an image before them or a button after them.
- A stack of buttons can be a fixed menu. When a pane beside it has more than
  three elements, the pane is one of the choices in the error.
- Two panes can have cells of one size. A grid ends where the space is much wider
  than between its other cells, and at the cells of another list.
- Side bars and the suggestions of the keyboard are not columns.
- `scroll left` and `scroll right` work as before.

This applies on iOS Simulator only, when the page is 600 points wide or more.
All iPhones in portrait are narrower. Android reports its scroll containers. The
`#N` numbers and the output of `ui` do not change.

## Alternatives and non-goals

- Make `ListDetector` find grids. This would change the `#N` numbers of `ui`.
- Swipe one pane, then the other. This sends gestures to a pane that the caller
  did not name, and an open detail can react to them.
- When one pane has a list and the other has only text, the list is still
  chosen, as before. Use `--in` for the text.
- Two panes that each have only one column of buttons, of one size and at the
  same heights, look like a grid with two columns. When the outline finds no
  lists in them, the old area is used. Use `--in`.

## Verification

- [Action and results](001-action.md)
