# 034/003 — Lists in one column are one area

On many Settings pages `scroll down` failed with `scroll_region: Cannot choose a
safe scroll area.` There was only one thing to scroll. The outline makes a list
of each kind of row, so one page can have a list of links, one of switches and
one of headings:

| Page, iPhone 17 Pro, iOS 26.5 | Lists | Position |
| --- | --- | --- |
| Accessibility | links, headings | mixed |
| Camera | links, switches | mixed |
| Display & Text Size | switches, texts, labels | mixed |
| General › Keyboard | links (y 134 to 328), switches (y 375 to 890) | one above the other |

## Design

`ScrollRegion.resolve` joins the lists when no scroll container is known and
every two of them are in one column: at least half the width of the narrower one
is inside the other.

| Lists in one column | Page below 600 points | Wider page |
| --- | --- | --- |
| Mixed: a row of one is between two rows of the other | One area | One area |
| One above the other | One area | `scroll_region` error, as before |

The limit of 600 points is that of [052](../052-scroll-columns/000-plan.md),
which keeps the error for two lists in the only pane of a wide page. The bounds
of the lists are not enough to see that they are mixed: a row that the lower
edge of a view cuts off still has its full frame, over the first row of the next
view.

- The area is the bounds of the visible rows of all these lists.
- The swipe moves to start on the nearest visible row that is not a heading. The
  middle of the area can be a space between two lists. The swipe is as long as
  before, or shorter when it would leave the area.
- After a swipe, a target above or below the rows, in the same column, also
  counts, because it scrolls with them. An example is a link in the last footer.
  This stays so for the whole search, because the end of a page can show only
  one list. Elements in a bar do not count, and neither do those that are still
  where the first screen had them.
- With one list, everything is as before. The `#N` numbers and the output of
  `ui` do not change, and no request is added.

iOS Simulator and Android use the same engine. Android reports its scroll
containers, so this applies there only to a page that has none.

## Limits

On a narrow page, two lists above each other that scroll separately are now one
area. A swipe moves only the list where it starts, and the search can end before
the other list is complete. Use `--in` for such a page.

## Checks

[ScrollColumnTests](../../../Tests/SimUseCoreTests/ScrollColumnTests.swift) has
185 pages of real apps. The area changes on 11 of them, from an error to one
area, and on each the swipe starts on a row. The tests also cover each cell of the table above, lists
that are not in one column, and the start of the swipe.
[ScrollEngineTests](../../../Tests/SimUseCoreTests/ScrollEngineTests.swift)
covers a target below the rows.
