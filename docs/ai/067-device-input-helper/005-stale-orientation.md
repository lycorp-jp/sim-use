# 067.005 — Old orientation of the display

| | |
| --- | --- |
| **Date** | 2026-12-28 |
| **Follows** | [002-coordinate-input.md](002-coordinate-input.md) |

## Problem

A touch goes through the orientation that `devicectl device info displays`
reports for the display. On an iPad this can be an old one. The touch then
arrives a quarter or half of a turn away, and the command reports success: a tap
at (200, 300) arrived at (534, 200). The check in 002 found only a difference of
180 degrees.

Measured on an iPad Pro 11 (iPadOS 26.7.4), with `devicectl device orientation set`:

- The display can miss a turn that comes soon after another one: 9 of 12 times
  with 0.4 s between the two, 3 of 10 times with 1.5 s to 2 s, and still 2 of 24
  times with 2.5 s. So a longer pause does not prevent it.
- After a turn by 180 degrees in one step, it occurred in 3 of 3.
- The report stays old until the next turn.
- The orientation of the device, the size of the app in front, the positions of
  `ui` and a screenshot were always correct.
- When the device goes to `faceUp`, the report becomes correct (3 of 3).

## Rule

`DeviceState.Screen` compares the orientation of the display with
`currentDeviceNonFlatOrientation`. That keeps the last orientation of a device
that lies flat, so a flat device is compared as well.

| Difference | Meaning | Result |
| --- | --- | --- |
| None | Usual | Send |
| 90 degrees, or the device gives no known orientation | The report is old, or the app does not turn | Compare the shape of the app in front with the reported screen. Send when they are equal |
| 180 degrees, iPad without a reported rotation lock | The report is old | Refuse |
| 180 degrees, iPhone or a reported rotation lock | Usual: the interface does not follow the device | Send |

A refusal is `stale_orientation` and sends nothing. sim-use does not correct the
orientation: idb does the conversion, and the device and the interface do not
always agree, so a wrong guess is again a wrong touch.

Input at a point, `tap` on an element, `ui --point` and the orientation in the
header of `ui` use the same rule. The header has no orientation when it is not
certain. An old orientation does not change the positions of `ui`.

The helper cannot read the app in front. It answers `orientation_unconfirmed`,
sim-use reads the size, and sends the request again with `frontAppSize`. This
code never reaches the user. Only a difference costs this read.

## What is recognized

**M** is measured with this change on the iPad above, **I** is inferred from the
rule and its unit tests. "Send" means that the tap arrived at its point.
Orientations have the names of the device.

An iPad with an app that turns. The device orientation is the real one, as in
each measurement. A device that lies flat after its last turn gives the same
orientation to the rule:

| Real orientation | Display: portrait | Display: landscapeLeft | Display: portraitUpsideDown | Display: landscapeRight |
| --- | --- | --- | --- | --- |
| portrait | Send (M) | Refuse (M) | Refuse (M) | Refuse (M) |
| landscapeLeft | Refuse (M) | Send (M) | Refuse (M) | Refuse (I) |
| portraitUpsideDown | Refuse (M) | Refuse (M) | Send (M) | Refuse (M) |
| landscapeRight | Refuse (M) | Refuse (M) | Refuse (M) | Send (M) |

When the device goes flat, the display becomes correct, so a flat device with an
old display was not produced. A tap on the flat device then arrived at its point (M).

The other cases:

| Device and app | Display | Result |
| --- | --- | --- |
| iPad, app that supports only portrait, held in landscape. iPadOS turns the interface and makes the app smaller | Correct | Send (M) |
| The same app, a quarter of a turn old | Old, in landscape | Refuse (M) |
| The same app, a quarter of a turn old | Old, in portrait | **Not recognized** (I): the app has the shape of the old report |
| iPad with rotation lock, held 90 degrees from the interface | Correct | Send after the comparison (I) |
| iPad with rotation lock, held 180 degrees from the interface | Correct | Refuse (I), although the point is right. See below |
| iPhone, app that does not turn, held in landscape | Correct | Send after the comparison (I) |
| iPhone, or iPad with rotation lock | Old, 90 degrees from the device | Refuse (I), when the shape of the app is not that of the old report |
| iPhone, or iPad with rotation lock | Old, equal to the orientation of the device | **Not recognized** (I): nothing is compared. Example: an iPhone in landscape, where a landscape app is replaced by a portrait one and the display stays in landscape |
| iPhone | Old, 180 degrees from the device | **Not recognized** (I): an app that supports one side of landscape looks the same |
| The device gives no known orientation | Correct | Send after the comparison (I) |
| The device gives no known orientation | Old | Refuse (I) when the shape of the app is not that of the old report. 180 degrees: **not recognized** (I) |
| An app in a window with another shape than the screen | 90 degrees from the device | Refuse (I), also when the display is correct |

The rule finds an old report only when it differs from the device. That is
complete for an interface that turns with the device, as in the first table. It
is not complete where the interface does not turn. An old display was not seen
on an iPhone, and `devicectl` cannot turn an iPad with the rotation lock on (M).
The case without a known orientation was not produced: a flat device keeps its
last orientation (M).

With the rotation lock of Control Center on, `currentDeviceOrientationLocked`
was still `false` (M). So the rule does not see that lock, and a difference of
180 degrees is refused. This was the same before this change, and it is the safe
side.

## Time

Median of 7 taps with `--no-wait`, debug build: 2.04 s without a comparison, and
3.35 s with one. The second value is from a build that always compares. A tap on
an element also reads the size for the check of the element at its point, in the
session that is already open, and again before the input. Home and the keyboard
have no point, so they do not need the orientation.

The size from an earlier `ui` would save this time, but the device can turn after
that `ui`. An old size together with an old orientation agrees, and the tap goes
to a wrong point. So the size is read each time.

## Repair

The hint tells to run `devicectl device orientation set faceUp` and wait 2
seconds, or to turn the device by 90 degrees and back. The first one repaired it
each time. A new turn is a turn that the display can miss, too, so it can need
one more try.

## Not part of this change

For an iPad app that iPadOS makes smaller, `ui` gives the positions of the app
and not of the screen. A tap at such a position arrives at another place. A tap
on the element is refused. This is not an effect of an old orientation: the
version before this change does the same.

The tests also found an app that got no touches at all: 4 of 50 times after the
app was ended and opened again at once, without a turn. The orientation was
correct, input at a point reported success, and the device found no element at
the place of a button. The version before this change has it too, and it occurred
in rounds that did not use sim-use before the restart. That was not repeated on
a device that never had sim-use. Home and a new launch repaired it each time. The
skill tells this, and `openAgainWithoutTouches` in the tests looks for it.
