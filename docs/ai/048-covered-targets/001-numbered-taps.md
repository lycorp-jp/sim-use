# 048/001 — Refuse numbered taps on covered targets

[CoveredTarget](../../../Sources/iOSSimBackend/A11y/CoveredTarget.swift) judges
the hit-test that `IOSSimTapCommand.verifiedTarget` already did.
[CoveredNumberedTargetTests](../../../Tests/CoveredNumberedTargetTests.swift)
has one test for each rule and counts the reads: one when the target gets the
touch, two when it does not, as before.

## Simulator checks

iOS 27.2, release build, running daemon.

| Case | Before | After |
| --- | --- | --- |
| iPhone 17 Pro, grid cell behind the tab bar | Reported success and changed the tab, 5 of 5 | Refused, names the tab |
| iPad mini, text field behind an input suggestion | Reported success and chose the suggestion | Refused, names the suggestion |

To look for false refusals, a temporary test ran the check on each of the 185
elements of seven screens in five apps, without a tap. It refused four. All four
were behind a tab bar or a suggestion. One group in Settings got the note about
an inner button, which is correct.

One tap in the original report took 10.41 s. Seven more taps on that row with
the old check took 1.9 to 3.1 s, so its cause is still unknown.
