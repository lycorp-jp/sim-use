# 058 — System alerts on a landscape screen: Action log

## Measurements before the change (2026-12-25)

Location alert of Maps, build of main `b01e11c`, a new alert for each tap.
The root had the landscape size in these runs.

| Tap | iPhone 17, iOS 27.2 | iPad mini, iPadOS 26.5 |
| --- | --- | --- |
| `--label` | 0 of 6 closed the alert | 0 of 3 |
| Point seen in the screenshot | 0 of 5, without a warning | 0 of 1, without a warning |
| Raw centre as a native point | 5 of 5 | 1 of 1 |

The last row shows that the frames are on the portrait axes and that the
hit-test uses them. In some other runs the root had the portrait size, and
there a label tap worked. The alert for contacts in Calendar on iPadOS 27.2
has the same frames, with its two buttons side by side.

## Changes

- `PortraitAxesAlert` recognizes the alert, finds the orientation, and moves
  the elements. It runs before the ordinary calibration.
- `AccessibilityFetcher` uses it for `ui`, for a selector, for `--point`, and
  for the calibration of a coordinate tap.
- The text of the orientation warning is shared with the calibrator.

Tests use the measured frames of both alerts, on both landscape sides. They
count the hit-tests: one for an alert, none for an ordinary landscape page
or an alert in portrait.

A hit-test at a point can return a raw frame that contains both the raw and
the visible point, for example near the left end of a button. The point
alone cannot tell if this frame is already correct. Such a hit is moved only
if the tree has an element with this label and this raw frame.

## Verification

The same alert, a new one for each tap, with the button that denies access:

| Tap | iPhone 17, iOS 27.2 | iPad mini, iPadOS 26.5 |
| --- | --- | --- |
| `--label` | 6 of 6 | 6 of 6 |
| `@N` | 6 of 6 | 6 of 6 |
| Visible point | 6 of 6 | 6 of 6 |

Each cell is three taps in `landscape-left` and three in `landscape-right`.
`ui` gives the same frames on both sides, and no warning.

The output of `ui` was compared between the old and the new build on iPhone:
Calendar and Contacts in both landscapes, Settings and the same alert in
portrait. It was identical.

On iPad mini, iPadOS 27.2, the location alert of Maps and the contacts alert
of Calendar closed in 12 of 12 taps: label, `@N` and visible point, once each
per alert and landscape side. `ui --point` at both ends and the center of a
button gave the frame of the full tree in 12 of 12 reads. In one of the 12
taps the root had the portrait size; that label tap worked too.
