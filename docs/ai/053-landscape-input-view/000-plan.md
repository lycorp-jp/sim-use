# 053 — Custom input views in landscape

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-26 |
| **Related** | #192, [Orientation calibration](../002-ios-orientation-self-calibration/000-design.md) |

On an iPad mini (A17 Pro), open the Playground’s `baseline-keypad` in landscape.
On iOS 26.5 the application and all 12 keys share one process and one flat
accessibility tree. The buttons have the same traits. Only the input view
and its editing toolbar report their frames on the portrait axes. Four keys
start below the landscape screen and disappear from the outline. On iOS 27.2
the same keys already have their correct frames.

The three calibration probes can run out on the keys. The fallback then
assumes landscape right even when the app reports landscape left. In that
case a query at Add found the 3 key.

## Decisions

Use the editor in the app window to establish orientation before trying to
place keys. Keep the existing probe limit for calibration. Only investigate
a mixed tree when editing in landscape with a rotated input assistant and
out-of-bounds buttons. Verify each suspect key at its proposed position
before using its frame. Limit this to 12 extra point queries per read. If
the sample cannot be verified within the budget, withhold uncertain targets
instead of guessing. Leave HID dispatch and the command interface alone.

## Verification

Compare both landscape directions on 26.5 and landscape right on 27.2 with
the Playground’s own geometry and event log. Check taps by identifier,
number and point. Measure tree and point reads against the same scene and
build settings. Include the portrait and landscape keypad baselines.
