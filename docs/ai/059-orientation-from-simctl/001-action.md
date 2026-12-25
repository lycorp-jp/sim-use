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

A blank web page that records each click. Tap at `(300,250)`, five taps for
each side and build:

| Device | Side | Before | After |
| --- | --- | --- | --- |
| iPhone 17, 27.2 | `landscape-left` | 0 of 5, all at `(574,152)`, with a warning | 5 of 5 |
| iPhone 17, 27.2 | `landscape-right` | 5 of 5, with a warning | 5 of 5 |
| iPad mini, 26.5 | `landscape-left` | 0 of 5, at `(833,494)`, with a warning | 5 of 5 |
| iPad mini, 26.5 | `landscape-right` | 5 of 5, with a warning | 5 of 5 |

In the first iPad run before the change, one click arrived late, together with
the next one. It was at the wrong place too.

"After" gives no warning, because the orientation is known.

## Case B: an alert on a tree marked as portrait

The location alert of Maps. The app was ended with the alert open and started
again. The tap was on "Don't Allow". Closed alerts:

| Device | Build | Label | Alias | Point in the screenshot |
| --- | --- | --- | --- | --- |
| iPhone 17, 27.2, both sides | before | 6 of 6 | not run | 0 of 6 |
| iPhone 17, 27.2, both sides | after | 6 of 6 | 6 of 6 | 6 of 6 |
| iPad mini, 26.5, `landscape-left` | after | 2 of 2 | 2 of 2 | 2 of 2 |
| iPad mini, 26.5, `landscape-right` | after | 2 of 2 | 1 of 1 | not run |

With an old `ui` of a portrait screen, a tap at the visible point also closed
the alert (iPhone, `landscape-right`, 2 of 2).

## Limits

- **No answer in time.** simctl has 2 seconds. On a very busy Mac one call took
  4.65 s. Then the behaviour is the same as before this change. In case B that
  means a portrait tree without a warning. This was probably the reason for one
  portrait tree on the iPad, in the first read after the start. The label tap
  still closed the alert.
