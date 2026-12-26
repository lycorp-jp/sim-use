# 034/004 — A target around the rows of a list

When the platform reports no scroll container, the area is the visible rows of
the list. `--until` looked only there. A link in the footer of the page was on the
screen, but the search ended with `scroll_end: No match.` Of the 185 saved pages
in [scroll-pages.json](../../../Tests/Fixtures/scroll-pages.json), 44 have one
list, and 40 of them show other elements above or below it.

## Design

An element counts when it is above or below the rows, its centre is in the same
column, and it is not a bar or a tab.

| Target | Result |
| --- | --- |
| A row and an element outside the list, both on the first screen | The row |
| Only outside the list, on the first screen | Found after 0 scrolls, with `outside the list` or `outsideList` |
| Outside the list, comes into view or moves after a swipe | Found, not marked |
| Still where the first screen had it | Not found after a swipe |

This replaces the rule of [002](002-visible-target.md) that a control outside one
clear list does not count. The other choice was to search the list first and to
use the visible target only at the end. That needs a swipe, and a swipe is not
always safe: on a form with three links that does not scroll, `scroll down --until
Goal` moved the finger by 78 points, and iOS opened the third link. This occurred
in 7 of 7 runs, with the button Goal visible all the time.

The cost is that a row further down with the same label, for example the label of
the page title, is no longer found first. `--in` with the area of the list, or
`--element-type`, finds it.

The last two rules apply inside the area too. A row that is cut off keeps its full
frame, which can cover a tab or a fixed button below the list. Before, the search
found that button after some swipes and not after others. To compare an element with
the first screen, the engine uses all that a selector can ask for, and only the
elements that were visible there, not one behind the keyboard.

iOS gives a tab the role `RadioButton` in a region `Group`, so the check for a bar
now includes the role. A bar inside a row's frame does not count, but a segment
between two rows does.

Joined lists ([003](003-joined-lists.md)) follow the same rules, also on the first
screen, where a tab counted before.

Nothing changes on a page without a list, with a scroll container, as on most
Android pages, with `--in`, or with panes. The area, the swipe and the number of
reads stay the same.

## Limits

- A segmented control has the same role as a tab, so its segments do not count
  outside the rows.
- A bar without a role or region of its own counts as an element of the page.
- On the first screen, a fixed button that a cut-off row covers is found without the
  mark, because an element inside a row looks the same.

## Checks

[ScrollEngineTests](../../../Tests/SimUseCoreTests/ScrollEngineTests.swift) covers
each row of the table, a title with the label of a row, bars that a cut-off row
covers, a row that was behind the keyboard, and a page without a list.
