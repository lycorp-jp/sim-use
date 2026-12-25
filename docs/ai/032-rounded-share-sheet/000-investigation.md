# 032 — Finding the edges of a rounded share sheet

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-25 |
| **Related** | #228, [020 activation point](../020-tap-activation-point/000-investigation.md) |

## Reproduction

On the revision before this fix, use an iPhone 17 Pro simulator in portrait
with the Playground installed and set `SIMULATOR_UDID` to its identifier.
On iOS 26.5 the test stops before tapping Copy. With the sheet still open,
compare the raw tree and the entries in the same response.

```sh
./scripts/test-runner.sh -t ShareSheetTests/copy
sim-use ui --device "$SIMULATOR_UDID" --json
```

## Evidence and root cause

With Xcode 27.2 and a0c1f75, the raw tree has a Copy button with identifier
`actionGroupCell`. It loses its frame during remote scene correction, so
the outline omits it. Reading the same sheet with d52912b gives Copy a
center of (59, 297), in the sheet's own coordinates. A hit-test there finds
the dismiss region. A hit-test at (68, 795) finds Copy. Since aef5331 the
reader withholds the frame when it cannot establish the translation.

Running `SIM_USE_NO_DAEMON=1 sim-use ui` under LLDB and inspecting
`RemoteFrameCorrector.offset` shows why. Both reads start at (80, 520)
and the remote root reports a width of 384 points.

| iOS | Horizontal limits at y = 520 | Width |
| --- | --- | --- |
| 26.5 | 12.57 to 389.24 | 376.67 |
| 27.2 | 8.87 to 393.01 | 384.14 |

On 26.5 the line crosses the top corners. Point queries at x = 10 and 391
hit the app at y = 520 but the sheet at y = 680. Even the search for a
popover arrow misses because the probes land four points beyond either
measured edge, outside the widest part of the sheet.

## Decision

If horizontal placement fails and the line is too short, measure once more
halfway between the detected top and bottom. Require the same process, a
span that covers the first line and agreement with the root width. Keep
the existing two-point tolerance and verify the translated control. A
larger tolerance alone would accept an inset as the origin. Leave uncertain
locations unavailable.

Check Copy and the document picker on iPhone and iPad, and compare the
sheet, scrolled sheet and popover baselines.
