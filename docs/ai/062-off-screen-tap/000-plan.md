# 062 — Targets whose tap point is outside the screen

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-26 |
| **Related** | [031 cut-off elements](../031-cut-off-elements/000-plan.md), [034 scroll until](../034-scroll-until/000-plan.md), [048 covered targets](../048-covered-targets/000-plan.md) |

## Background

The outline lists an element when any part of it is on the screen. A tap goes to
the centre of the whole frame, which can be outside. HID moves such a point to
the edge of the screen, so nothing or something else gets the touch, and the
command reported success.

In Settings on an iPhone 17 Pro, the last row can show 8 points (y 866 of 874,
height 52). The tap went to y 892, by label and by number, and the page did not
open.

## Change

On an iOS Simulator, a tap whose point is outside the screen is refused. The
target gets no touch. (`paste` can have closed an open menu before.) The message has the point and the part that shows, and the hint has the
`scroll` command that finds the element.

- It applies to `tap`, `long-press`, tap steps of `batch`, and
  `paste --target-id`, by number and by all selectors. Coordinates are sent as
  before.
- The point that the command would really touch counts. An activation point on
  the screen is tapped, also when the centre is outside.
- The screen is the one of the outline: the frame of the app, or the size of the
  interface on the open iPhone Duo. `batch` does not know the display. It takes
  the size of its calibration when that is the frame of the app with its sides
  swapped.
- A number whose cached point is outside skips the point read, which has no
  screen to compare with, and is checked with the whole screen.
- With `--wait-timeout`, a selector waits until the element is on the screen. A
  number does not wait.
- A `batch` step after an earlier input first reads again and waits as for a
  moving target ([022](../022-batch-target-rest/000-investigation.md)). Its
  snapshot can be from before a swipe, or a page is still coming in.
- No other request is added, with one exception: when the point read finds the
  element but the calibration shows a smaller screen, the whole screen is read.

## Decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Refuse | Tap the centre of the part that shows | In the example, the search bar is in front of the 8 points and gets the touch. Only another hit-test can tell. The tap would also go to another place than the frame in the outline says. |
| Keep the element in the outline | Leave it out, as a covered one (048) | A tap on it is refused now, so it cannot reach something else. The line tells that there is more to scroll to, and tall texts would go away. |

Android does not need this. The frames that it gives end at the visible part.

## Known limits

- `scroll` cannot move everything, for example a widget at the edge of the home
  screen.
- `scroll` ends at once when another element with the same name is on the screen,
  as with an icon and a widget of one app.
- `batch` prints the message of an error without its hint, as for all errors.
- In a web page, an element whose centre is outside the screen is not listed.
