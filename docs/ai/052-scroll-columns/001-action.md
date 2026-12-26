# 052/001 — Results on saved pages and simulators

## Saved pages

[scroll-pages.json](../../../Tests/Fixtures/scroll-pages.json) has 185 different
pages that `ui` printed for real apps on iOS 27.2: 109 narrower than 600 points
(iPhone and the closed Duo) and 76 wide (iPad mini and the open Duo). It has
only frames, roles, lists and regions, no text. The pages were saved with
different builds, so they show layouts, not the result of a build.
`ScrollColumnTests` compares the area of the old and the new rule on each page:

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

iOS 27.2. The old build is a clean main at `b01e11c`. All runs of the new build
in the table used `9e67f42`, with main at `de34055` merged in. The bar with
keyboard suggestions was in front of both panes in the runs with the grid.

| Page | Old | New |
| --- | --- | --- |
| Duo, grid beside an open detail, target only in the grid | "Reached the end of the list after 3 scrolls". Only the detail moved | Error with two areas. With the first one copied, found after 1 scroll |
| iPad mini in landscape, same page | Only the detail moved in 4 of 4 runs: 2 with "Reached the end of the list", 2 with `scroll_no_movement` | Error with two areas. With the first one copied, found after 1 scroll |
| Duo, grid beside an empty detail | `scroll_no_movement` | Found after 1 scroll |
| Duo, Settings | Only the sidebar is used | Error with two areas. Each one copied scrolls its own pane |
| iPad mini in landscape, Settings and Contacts | `scroll_region` without a usable area | Error with two areas. Each one copied scrolls its own pane |

An independent check of the Duo pages with the grid, and of the new build in
Settings, used `b01e11c` and `4eaefd4` and got the same results.

The right pane of Contacts moves, but it needs about 3 s to come to rest, which
is the limit after a scroll without a target. Thus `scroll down --in` often ends
with `scroll_timeout` there. The rate changes with the state of the simulator,
from 1 of 6 to 8 of 8 for the same old build. With the builds in turn, it was 8
of 8 with `b01e11c`, 7 of 8 with `de34055` and 7 of 8 with `9e67f42`. This is
not new. A search with a target uses the full time limit and found its target in
3 of 3 runs.

In portrait, both panes of Settings fit on the iPad mini and nothing can scroll.
