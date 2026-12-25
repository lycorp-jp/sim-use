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
| iPhone 16 Pro, 18.5 | `landscape-left` | 0 of 5, at `(574,152)`, with a warning | 5 of 5 |
| iPhone 16 Pro, 18.5 | `landscape-right` | 5 of 5, with a warning | 5 of 5 |

In two `landscape-left` runs before the change (iPad and 18.5), the first click
arrived late, together with the second one. It was at the wrong place too.

On the iPhone Duo (27.2, closed and open) both builds were right in 20 of 20
taps without a warning, because CoreDevice gives its orientation.

"After" gives no warning, because the orientation is known.

## Case B: an alert on a tree marked as portrait

The location alert of Maps. The app was ended with the alert open and started
again. The tap was on "Don't Allow". Closed alerts:

| Device | Build | Label | Alias | Point in the screenshot |
| --- | --- | --- | --- | --- |
| iPhone 17, 27.2, both sides | before | 6 of 6 | not run | 0 of 6 |
| iPhone 17, 27.2, both sides | after | 6 of 6 | 6 of 6 | 6 of 6 |
| iPad mini, 26.5, both sides | after | 4 of 4 | 5 of 5 | 4 of 4 |
| iPhone 16 Pro, 18.5, both sides | after | 3 of 3 | 1 of 1 | 6 of 7, see below |

With an old `ui` of a portrait screen, a tap at the visible point also closed
the alert (iPhone 17, `landscape-right`, 2 of 2).

## Changes after the first measurements

- **The limit is 5 seconds, not 2.** On a very busy Mac the first read was
  portrait three times, on 18.5 and on the iPad. One of these reads took 8.9 s,
  and a direct simctl call once took 4.65 s.
- **Without an answer there is a warning.** With 5 seconds it happened once
  more, in the first read after the simulator started (15 s for the read). The
  tree was portrait and `ui` gave the warning.
- **Two screens that agree are an answer.** On the iPhone Duo both integrated
  screens always gave the orientation of the screen in use: closed, open, both
  landscapes, and folded while in landscape.

The review found three more cases, which unit tests now cover:

- CoreDevice listed the display without a rotation, and simctl had no answer.
  The placeholder for the rotation then counted as portrait, without a warning.
- Two integrated screens, and one of them gave no orientation.
- An answer that has no room for a scene smaller than the display.

The 18.5 tap that did not count was on such a portrait tree. Maps can show a
contacts alert after the location alert, and the script did not tell them apart
yet, so it is not certain that the tap missed. The later 18.5 taps used the
title of the alert.

CI then showed that the wait for simctl held one of the few threads of the Swift
pool (3 on the runner). The wait is now on a Dispatch thread. With a pool of one
thread and a child that does not answer for 2 s, other work waited 1.7 to 1.8 s
before and 0 s after (3 runs each). The limit counts from the start of the child
process; a wait for a thread before that is not part of it.

The table has the runs before and after these changes. After them: 18.5 both
sides, and the iPad in `landscape-right`.

## Limits

- **No answer in time.** The page is still guessed, or the alert stays on the
  portrait tree. Both give the warning.
- **iPhone Duo.** An open Duo in landscape has the alert problem of 058. The
  check does not run there, because CoreDevice already gives the orientation.
  This is older than this change and needs its own fix.
