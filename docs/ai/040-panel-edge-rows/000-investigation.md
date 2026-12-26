# 040 — Rows at the edges of a sheet

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-25 |
| **Related** | [031 Cut-off elements](../031-cut-off-elements/000-plan.md) |

## Reproduction

On 9e4122d, open the Playground's `baseline-sheet-scrolled` on an iPad
mini running iOS 26.5 in portrait. Read the outline and tap the number of
Option 15. The app records a miss. Reopen the scene and run the following
commands to expose the bottom edge. Tap the number of Option 29.

```sh
sim-use swipe 320,510 320,550 --delta 2 --duration 0.8 --post-delay 0.5 --device "$SIMULATOR_UDID"
sim-use ui --device "$SIMULATOR_UDID"
```

Check the position before scoring. A row near the bottom can be visible
and receive a touch at one offset but miss it a few points farther down.

## Evidence

In a debugger, stop in `CutOffElements.find` and compare the visible mask,
the centres sent to the hit-test and the resulting verdicts.

- Option 15 at y = 244.5 is absent from the visible list but answers its
  own hit-test. Its frame overlaps the top of the navigation group at
  y = 246.5. Option 16 at y = 288.5 is visible but covered by that group.
  Option 17 at y = 332.5 receives the touch.
- After the drag, Option 29 at y = 890.5 is the last element and appears
  in the visible list. There is no transition to a hidden row below it to
  start the existing check. At x = 162, a point query finds this row at
  y = 883 and finds nothing at y = 887 or 891.

## Decision

In the same column, if a row farther inside the panel is covered, treat the
row just outside it as covered too. Require evidence of a bar across this
boundary and a reachable row farther in. For the other end, check the last
row of a regular column with evidence of clipping at its start. A bounding
box made from the rows themselves would include the very rows being tested.
