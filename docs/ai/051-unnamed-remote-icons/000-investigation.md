# 051 — No note for an unnamed icon of another process

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-26 |
| **Related** | [032 Rounded share sheet](../032-rounded-share-sheet/000-investigation.md) |

## Problem

On the inner display of an iPhone Duo in landscape (iOS 27.2), each `ui` on the
settings page of an app said that some elements have no frame and that a tap on
them fails. All elements in the outline had a frame, and taps worked.

## Cause

A hit-test at (913, 93) found the signal icon of the status bar. The system
process owns it. It has no label and no value, and reports the frame
(91.7,36 6.7x23.7). That frame is in portrait space: rotated to landscape, it
contains the point.
[RemoteFrameCorrector](../../../Sources/iOSSimBackend/A11y/RemoteFrameCorrector.swift)
compares the point with the frame as reported, does not find the place, and
takes the frame away. An element without a frame is not in the outline.

The same result also turned off the search for cut-off elements and for web
controls, because it said that the read has moved frames.

## Change

A generic element without a label and a value, smaller than 44 points in each
direction, still loses its frame, but gives no note and does not turn off the
other searches. Any other element that loses its frame gives the note as before:
one with a name, a control, a group, or a large area without a name, which can
be the content of another process.

A point query on such an icon still gives the note, because the caller asked
for that place.

| Decision | Options considered | Reason |
| --- | --- | --- |
| Ignore the loss of the icon | Rotate the frames of the system process | The icon has no name, so its line in the outline has no use. No other element with such a frame is known. |
| A rule for size, role and name | The identifier of the status bar | The identifier is private and can change. |

## Checks

`RemoteFrameCorrectorTests` uses the point and the frame of the real icon. Both
new conditions failed before the change. A name, a value, another role or a
larger size keeps the note.

iPhone Duo simulator, inner display, iOS 27.2, release builds:

- On the settings page, the note came with 3 of 3 reads before and 0 of 3 after.
  The 18 elements are the same. The read has 7 more requests, for the search for
  cut-off elements that now runs.
- The first screens of four other apps have the same elements and no note with
  both builds.
