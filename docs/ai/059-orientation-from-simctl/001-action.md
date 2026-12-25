# 059 — Read the orientation from simctl: Action log

## What simctl reports (2026-12-26)

- iPad mini, iPadOS 26.5: six rotations with all four orientations. The
  answer was right when asked at once and one second later, and matched `ui`.
- iPhone 17 Pro, iOS 26.5: right for Calendar in both landscapes. Settings
  stayed in portrait while the device was turned, and simctl also said
  portrait. So it is the orientation of the interface, not of the device.
- iPhone 17, iOS 27.2: right in 5 of 5 reads while the tree of the alert was
  marked as portrait.
- One call took 0.14 to 0.25 s (8 calls).

## Case A: a landscape page without elements

iPhone 17, iOS 27.2, a blank web page that records each click. Tap at
`(300,250)`, five taps for each side and build:

| Side | Before | After |
| --- | --- | --- |
| `landscape-left` | 0 of 5, all at `(574,152)`, with a warning | 5 of 5 |
| `landscape-right` | 5 of 5, with a warning | 5 of 5 |

"After" gives no warning, because the orientation is known.
