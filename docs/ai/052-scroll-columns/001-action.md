# 052/001 — Results on saved pages and simulators

## Saved pages

[scroll-pages.json](../../../Tests/Fixtures/scroll-pages.json) has 185 different
pages that `ui` printed for real apps on iOS 27.2: 109 narrower than 600 points
(iPhone and the closed Duo) and 76 wide (iPad mini and the open Duo). It has
only frames, roles, lists and regions, no text. `ScrollColumnTests` compares the
area of the old and the new rule on each page:

| Pages | Same area | One pane | Error with choices |
| --- | --- | --- | --- |
| 109 narrow | 109 | 0 | 0 |
| 76 wide | 61 | 5 | 10 |

The 15 pages that change all have two real panes:

- 5 show a grid beside an empty detail. The old swipe started in the middle of
  the screen, outside the grid.
- 6 show the same grid beside an open detail with its own grid. The old swipe
  started in the detail.
- 3 show Settings. In two, the old rule used only the list of the sidebar. In one
  it gave an error without a usable area.
- 1 shows Contacts. The old rule gave an error without a usable area.

The first version of the rule passed on the first 179 pages, but not on an iPad
in landscape. The tab bar at the top joined the two panes, and the wrong one was
swiped again. The six landscape pages were added after that.

## Simulators

iOS 27.2, the old build is main at `b01e11c`:

| Page | Old | New |
| --- | --- | --- |
| Duo, grid beside an open detail, target only in the grid | "Reached the end of the list after 3 scrolls", the grid did not move | Error with two areas. With the first one copied, found after 1 scroll |
| Duo, grid beside an empty detail | `scroll_no_movement` | Found after 1 scroll |
| Duo, Settings | Only the sidebar scrolls | Error with two areas. Each one copied scrolls its own pane |
| iPad mini in landscape, same grid and open detail | "Reached the end of the list after 3 scrolls" | Error with two areas. With the first one copied, found after 1 scroll |
| iPad mini in landscape, Contacts | `scroll_region` without a usable area | Error with two areas. Each one copied scrolls its own pane |
| iPad mini in landscape, Settings | `scroll_region` without a usable area | Error with two areas. Each one copied scrolls its own pane |

The right pane of Contacts needs about 4.7 s to come to rest. With the same
`--in`, one of four runs of the new build ended with `scroll_timeout`; the old
build passed three of three. The path for `--in` did not change.

In portrait, both panes of Settings fit on the iPad mini and nothing can scroll.
The bar with keyboard suggestions was in front of both panes in the runs with
the grid.
