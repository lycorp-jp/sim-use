# 058 — System alerts on a landscape screen

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-26 |
| **Related** | [Orientation calibration](../../../Sources/iOSSimBackend/A11y/OrientationCalibrator.swift) |

## Problem

On a landscape screen, the elements of a system alert (location, contacts)
have their frames on the portrait axes, while the root has the landscape
size. A label tap converted those frames a second time and went to another
place, and the command reported success. Calibration could also "confirm"
portrait, because a hit-test at the raw frame does return the element. A tap
at the point seen in the screenshot then missed without a warning.

## Decision

Recognize this case before calibration, and convert the elements to the
place where the screen shows them. All later steps then see an ordinary
landscape tree.

1. The only root is an application with the landscape size of the display,
   there is text, and every text is taller than wide. No other screen pays
   anything.
2. One hit-test at the raw centre of a button must return this button with
   this frame. The button must be one that a landscape frame could not
   explain.
3. The orientation is the one in which all texts are above all buttons. The
   order of the buttons is not used, because they can be side by side.
4. If the order does not decide, ask CoreDevice. If that has no answer, use
   the usual guess with the usual warning.

"An element is beyond the landscape screen" is not a usable sign: it is true
on iPhone, but on iPad the raw frames of an alert fit in both sizes.

The deeper read and the check for cut-off elements are left out for such an
alert. Both compare with frames that are not converted.

## Limits

- Texts that are upright for another reason cost one hit-test. The answer
  has the normal frame, so the ordinary calibration follows.
- The first `ui` while the alert appears can still show the frames that are
  not converted (8 of 8 on iPadOS 27.2). The next read, about 0.4 s later, was
  right. Taps from that first read closed the alert in 4 of 4 tries. The cause
  is not confirmed.
- A tree with the portrait size at the root is not changed. A label tap
  works there.
- An orientation that is a guess on a page with no readable element is a
  separate problem and is not changed here.
