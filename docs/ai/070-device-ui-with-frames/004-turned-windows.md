# 070 — The keyboard of a turned iPad

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-29 |
| **Related** | [000](000-plan.md), [053](../053-landscape-input-view/000-plan.md) for a simulator |

## Problem

When an iPad is not in portrait, `ui` gave the keys of a keyboard at wrong
places: in the axes of the screen in portrait. This applied to the keyboard of
the system, to the `inputView` of an app, and to the row with Undo and Redo. All
other elements were right. A tap on such a key by its number or identifier was
refused, because the device found a different element there. A tap at the
coordinates from `ui` went to a wrong place.

An iPhone in landscape does not have the problem.

## What the device tells

The keyboard has its own window, `UIRemoteKeyboardWindow`. On an iPad this
window does not turn with the screen. Three attributes of the device show this:

| Attribute | Gives |
| --- | --- |
| 5001 of the app | its windows |
| 5007 of a window or of an element in it | the corner of the interface, in the axes of the window |
| 2095 of a window | all elements in it |

Measured with the page `baseline-keypad` on an iPad Pro 11 (834 x 1194 points):

| Interface | 5007 in the window of the app | 5007 in the window of the keyboard |
| --- | --- | --- |
| portrait | (0, 0) | (0, 0) |
| landscape right | (0, 0) | (834, 0) |
| landscape left | (0, 0) | (0, 1194) |
| portrait upside down | (0, 0) | (834, 1194) |

On an iPhone 15 Pro Max, the corner for the keypad was (0, 0) in both landscape
directions, and the frames were right.

## Design

[TurnedWindowCorrection](../../../Sources/iOSDeviceBackend/Frames/TurnedWindowCorrection.swift)
converts the frames and the activation points of a window only when all of
these are true:

1. The interface is not in portrait, and its orientation is certain.
2. 5007 of the window is the corner of the interface on the screen in portrait.
   This follows from the orientation, so the two answers of the device agree.
3. The window has the size of the screen in portrait.
4. A hit test at the middle of one of its elements finds that element. A hit test
   uses the axes of the screen in portrait, so this is the same place as the
   converted one. At most 3 elements are asked for.

If not, the frames stay as the device gives them. Then a tap on the element is
refused, as before.

For an element from a hit test, condition 2 and a frame that contains the point
are enough.

When the correction of a web page fails, the answer is the list of the device and
is reported as not complete. Then no window is asked for: the connection can be
gone, and one more request would lose the list.

A version of iOS that turns the window gives the corner (0, 0), and nothing is
converted.

## Cost

A screen in portrait costs no request. In other orientations, a complete read
sends 1 request for the windows and 1 for each window. A window that did not turn
costs 1 for its frame, 1 for its elements, and 1 to 3 hit tests. This does not
depend on the number of keys. A hit test on an element costs 1 more.

`sim-use ui` in landscape on an iPad Pro 11, old and new build in turn, median of 11:

| Screen | Before | After |
| --- | --- | --- |
| system keyboard over a sheet, about 60 elements | 1.00 s | 1.15 s |
| no keyboard | 0.46 s | 0.51 s |

## Other windows on the iPad

- **Floating keyboard:** the window is the same. The keys were at their places,
  and a tap on `h` arrived.
- **App in a small window, portrait shape:** the corner of the keyboard is (0, 0).
  Nothing is converted.
- **App in a small window, landscape shape:** the window of the keyboard gives the
  corner and the size of a full screen. Only condition 4 stops the conversion.
  iPadOS shows this app at a smaller scale, and all positions of `ui` are in the
  coordinates of the app and not of the screen. This was so before, and taps are
  refused. It is a different problem.

## Not checked

- The keyboard of another developer. On the iPhone, such a keyboard gave places
  that do not look right. The cause is not known.
- The field that `type` and `paste` find by themselves keeps its frame. They know
  the field by its identity and do not use its place.
