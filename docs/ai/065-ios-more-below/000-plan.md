# 065 — More content below the screen on an iOS Simulator

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-26 |
| **Related** | [055 more below on Android](../055-more-below/000-plan.md), [031 cut-off elements](../031-cut-off-elements/000-plan.md), [052 scroll columns](../052-scroll-columns/000-plan.md) |

## Background

On Android, `ui` ends with ``More below: `sim-use scroll down`.`` when a list goes
on below the screen. iOS does not say where a page scrolls or how long it is, so
055 left it open.

## The two signs

One of them is enough:

1. **A hidden element below the visible ones.** 031 compares the list of all
   elements with the list of the visible ones, and reads the frame of the first
   hidden element after a visible one. When it is below the screen, or below the
   visible element before it, the list goes on. At the end of a page there is
   also such a pair, the title and the first row, but that row is above.
2. **An element that the lower edge of the screen cuts.**

Both use what the read has already. No request is added.

The line and the JSON key `data.moreBelow` are the same as on Android.

## No hint

- **A web page, or an alert.** The step of 031 does not run there.
- **The home screen.** The edge can cut a widget, and nothing scrolls it.
- **A keyboard.** It covers the end of the list.
- **`scroll down` cannot choose an area, or takes another one** than that with
  the sign. In a panel or a scroll container, a cut element must be inside it in
  the tree. A hidden element has no place in the tree, so the visible element
  before it must be inside. When the frame of that one was not read, there is no
  hint. For a list that only the outline knows, a row in the same column is
  enough. This also leaves out two lists side by side, as in Settings on an
  iPad. Android adds `--in` there.
- **Only an image is cut.** It can be a background that is larger than the screen.
- With more than 500 elements or `--max-probes 0`, only the second sign works.

As on Android, no line is not proof of the end. A list whose last visible row
ends just above the edge can have none, when iOS has no element for the next row.

## Results

Each position is a read, then `scroll down`, or a swipe when `scroll` refuses.
The line is right when the content moved. Commit `b834313`.

| Device | More below | With the line | End | Wrong line |
| --- | --- | --- | --- | --- |
| iPhone 17 Pro, iOS 26.5, 24 screens | 47 | 42 | 21 | 0 |
| iPhone 17 Pro, iOS 27.2, 20 screens | 46 | 40 | 18 | 0 |
| iPad mini, iOS 26.5, 21 screens | 23 | 19 | 21 | 0 |
| iPhone Duo, iOS 27.2, open, portrait, 10 screens | 13 | 10 | 10 | 0 |
| iPhone Duo, iOS 27.2, open, landscape, 10 screens | 20 | 12 | 10 | 0 |

Lists with a tab bar, a floating search field or a toolbar at the lower edge were
read at 3 to 6 positions on each device. There was no line at the end of any.

On the Duo, 9 of the 11 missing lines are on screens with two lists side by side.
