# 052/001 — Results on saved pages and simulators

## Saved pages

[scroll-pages.json](../../../Tests/Fixtures/scroll-pages.json) has 185 different
pages that `ui` printed for real apps on iOS 27.2: 109 narrower than 600 points
(iPhone and the closed Duo) and 76 wide (iPad mini and the open Duo). It has
only frames, roles, lists and regions, no text. The pages
were saved with different builds, so they show layouts, not the result of a
build. `ScrollColumnTests` compares the area of the old and the new rule on each
page:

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

iOS 27.2. The old build is a clean main at `b01e11c`, the new build is
`4eaefd4`. The bar with keyboard suggestions was in front of both panes in the
runs with the grid.

| Page | Old | New |
| --- | --- | --- |
| Duo, grid beside an open detail, target only in the grid | "Reached the end of the list after 3 scrolls". Only the detail moved | Error with two areas. With the first one copied, found after 1 scroll |
| iPad mini in landscape, same page | Only the detail moved in 4 of 4 runs: 2 with "Reached the end of the list", 2 with `scroll_no_movement` | Error with two areas. With the first one copied, found after 1 scroll |
| Duo, grid beside an empty detail | `scroll_no_movement` | Found after 1 scroll |
| Duo, Settings | Only the sidebar is used | Error with two areas. Each one copied scrolls its own pane |
| iPad mini in landscape, Settings and Contacts | `scroll_region` without a usable area | Error with two areas. Each one copied scrolls its own pane |

The runs of the new build with an empty detail, Settings and Contacts used
`a75c411`. The later change only affects panes with lists that the outline
numbers, and gives the same result on all saved pages. An independent check repeated
the Duo runs with `4eaefd4` and got the same results.

The right pane of Contacts needs about 4.7 s to come to rest, which is near the
time limit of a scroll without a target. With the same `--in`, both builds in
turn, 1 of 6 runs of each build ended with `scroll_timeout`. This is not new.

In portrait, both panes of Settings fit on the iPad mini and nothing can scroll.
