# 034 — Scroll to a visible element — Action log

> 2026-12-25 — [041](../041-scroll-timeout/000-plan.md) replaces the per-swipe
> estimate for searches. The measurements below describe the original loop.

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-25 | Added a shared loop and two device adapters. Kept the old preset paths. | [Plan](000-plan.md) |
| 2026-12-25 | Used visible list rows on flat sheets, checked edge matches and allowed for slow reads. | [Panel clipping](../031-cut-off-elements/000-plan.md) |
| 2026-12-25 | Preserved the requested deep-read mode during polling and excluded other columns from edge checks. | [Tests](../../../Tests/SimUseCoreTests/ScrollEngineTests.swift) |

## Outcome (as of 2026-12-25)

`Sources/SimUseCore/ScrollEngine.swift` checks the initial screen and the
settled result of each swipe. It uses the same selectors as wait and the
same alias publication as other actions. Private reads never change the
agent's table. A poll can skip a deep read while the screen moves.
The original mode determines whether it is complete and is saved with the
final numbers. `ScrollRegion.swift` limits the gestures and the match
centres. On an iPad sheet the tree can have no scroll container and the
detected list bounds can include offscreen rows. The visible rows give a
better starting point for a swipe.

On iOS Simulator, a match at the edge of the area can share a horizontal
band with a control outside the list or one that stayed in place. Controls
wholly to the left or right of the scroll area are ignored. In that
case one shorter swipe can move it inward. This costs no extra point query.
A remaining obstruction gives an error without a number. Android uses the
foreground tree, scrollable nodes and visible bounds without the edge check.
A search on a slow screen allows time for two reads before giving up on a
single swipe. The overall budget still applies. A read already in flight
can finish after the deadline.

## Verification

- On an iPad mini running iOS 26.5, searched from the top of the sheet for
  Option 28 and from the bottom for Option 13. The returned numbers led to
  the expected app events after three and one swipes respectively. The
  landscape search for Option 28 took three swipes and also reached the row.
  The portrait searches took nine and five full tree reads, then nine
  and four on a repeat. Each count matched its receipt. The trees themselves use point queries.
- On Android 16 the scroll list exposed row_28 and an immediate second
  search took zero swipes. On the sheet a search for Choose also took zero
  swipes. Tapping its number produced the choose event.
- On iPhone 17 Pro, iOS 26.5, Safari, the 1,000-row long.html scene showed
  three limits during development. The default 15 s ran out after two
  swipes. With 45 s, four swipes exposed Icon 60 in the outline under the
  collapsed address bar. The tap did not reach the page. With a content
  rectangle (`--in 0,110,402,610 --timeout 60 --max-scrolls 9`) the page
  received icon-60 after seven swipes and a tap. These coordinates are
  specific to this device.
- With the edge check, a 60 s search without a rectangle stopped after the
  fifth swipe with an unknown result and no alias. A subsequent ui read
  showed only system and browser controls. A separate default-budget run
  timed out after one swipe. Both failures stopped before a tap.

## Deviations from plan

The initial full-screen stroke started on the iPad title bar when searching
upwards. The implementation now uses the visible part of a flat list. The
edge check uses outline positions because a point query can return the same
icon even when the browser receives the touch.

## Open questions

The cause of the missing page after scrolling remains open. Use a rectangle
inside the page and check actual app state after tapping.
