# 053 — Verifying the position of a custom keypad

[AccessibilityFetcher](../../../Sources/iOSSimBackend/A11y/AccessibilityFetcher.swift)
tries the on-screen editor first when an input view reports mixed axes.
It still has three orientation probes. Changing the order matters for a
left rotation, where the old fallback selected the opposite direction.

[LandscapeInputView](../../../Sources/iOSSimBackend/A11y/LandscapeInputView.swift)
looks for a landscape app with an active editor, Undo and Redo stacked
vertically, and a button beyond the short edge of the display. It looks
only at direct children. Buttons on opposite sides of that edge must
share both a horizontal interval and a height in portrait coordinates.
The height gives the displayed key width, rounded to the nearest point
to allow for fractional layout. This keeps a small app button aligned
with a keypad row out of the verification budget.

A full read asks for the element at the proposed center in UI points.
The hit must match the process, unique identifier, role and original frame.
Each candidate costs at most one query, with a limit of 12 per read. A
point query already has a hit and uses it directly. No touch is sent
during verification. The frame and activation point move together.
Unconfirmed candidates lose their coordinates so a selector cannot
dispatch a tap to the old center.

A narrow label such as `$` beside an amount field can make the page look
like a [landscape alert](../058-landscape-alert/002-input-page.md).
Both the full read and coordinate calibration check for an alert first.
They use the same `LandscapeInputEditor.frame` check as the keypad to
keep the app in UI coordinates. The regression test covers both rotations
and checks that the alert path uses no probes before editor calibration.

## Limits

The check addresses the flat tree seen on the iPad mini. A keyboard with
no input assistant or keys of different widths in a row may still report
incorrect frames. A regular button with the same interval and size as a
key can still be mistaken for a candidate.
The check does not establish where every other control in the keyboard
window belongs. For example, the disabled Paste shortcut on iOS 26.5 still
reported a portrait frame. The original report used an older build. In the current
right landscape sample the app buttons already worked before this change.

## Reproduction and counts

Use the iOS Playground with a per-device daemon. Open `baseline-keypad`
on an iPad mini (A17 Pro) and compare `SIM_USE_STATS=1 sim-use ui --json`
with the scene's frames. The following are point queries for one read
with Xcode 27.2. Each read requested the full tree once.

| System and direction | Before | Editor first | With verification |
| --- | ---: | ---: | ---: |
| 26.5 right | 75 | 73 | 85 |
| 26.5 left | 106 | 88 | 100 |
| 27.2 right | 65 | — | 65 |

The total includes coverage probes, which depend on the orientation.
Each of the 12 keys required one extra query after orientation was fixed.
The left landscape run now selected landscape left. Both directions
reported all 12 key frames. The largest difference between an activation
point and the corresponding key center was less than 0.17 points.

The app logged a single event for each of 17 taps in each of the three runs. The
checks used both identifiers and points for Add, Subtract, Reset, 5, 8
and 00, identifiers for 3, 6 and 9, and numbered references for 5 and Done.

The `ios-keypad` and `ios-keypad-landscape` baselines ran on both systems
with one cold and one warm read. Each run found, placed and named all
16 targets and delivered all 15 taps to their intended controls. The
landscape baseline no longer needs the 12 issue #192 exceptions.

The editing shortcut label varied between `Undo` and `undo` in the raw
trees of separate app launches. Keeping the same app running on 27.2
and restarting only the daemon for each build (new, original, new)
gave identical outlines, entries and counts on all three reads.

After narrowing the row check, an offline replay inserted a 32-point
square app button before the keys in both 26.5 trees. The button kept
its frame and activation point on full and point reads. All 12 keys in
each tree matched the recorded frames using 12 probes. The 27.2 tree
still skipped correction.

After the alert fix, a repeat on iPadOS 26.5 in landscape left matched
all 12 key frames. The app received one event each for 5, 9, 00 and Add.
The first Maps read during launch warned that orientation was uncertain
and guessed right. A fresh read of the stable location alert reported
left. Tapping the denial button by label returned to Maps and changed
its location authorization from unset to denied.
