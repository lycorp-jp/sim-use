# 061 — System screens on the open iPhone Duo in landscape

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-26 |
| **Related** | [060](../060-duo-landscape-alert/000-plan.md), [058](../058-landscape-alert/000-plan.md) |

## Problem

On the open iPhone Duo in landscape (iOS 27.2), 060 corrected the frames of a
complete alert. Other screens of the system also have their frames on the
portrait axes:

- **Home screen.** `tap --label Settings` reported success and opened nothing, on
  both sides. This is more common than an alert.
- **Control Center and Notification Center.**
- **An alert left open by an app that was ended and started again.** The tree has
  only the status bar. The hit-tests add the alert later, after the check of 060.
  In `landscape-left` a tap missed and reported success, and in
  `landscape-right` the buttons were not found.

## Measurements

| Screen, landscape | Root | Frames |
| --- | --- | --- |
| Home screen, Control Center, Notification Center, lock screen (left), alert, only the status bar | 466x678 | On the portrait axes |
| Settings, Maps, Safari, Calendar, Contacts, an empty app, an app only for landscape | 669x951 | Correct |
| An app only for portrait | 469x669 | Correct |

466x678 is the size of the closed Duo. When Settings was opened from the home
screen, or before the device was opened, the root and the frames changed
together. No screen had the root 466x678 and correct frames.

A hit-test at the clock of the status bar does not find the clock, so it cannot
be the proof. On the home screen it finds the icons, but not the widgets.

## Decision

Only when the orientation is known to be landscape, which today is the open Duo:

1. When the root does not have exactly the size of the closed screen, change
   nothing and send no hit-test. "Similar" is not enough, because of 469x669.
2. When the tree has texts of two or more characters and all of them stand upright,
   turn it. This needs no hit-test, and a hit-test could not prove it: the elements of the status bar are not found,
   and in Notification Center the clock gets the hits at the icons behind it.
3. Otherwise, as on the home screen, one hit-test must find a button at its raw
   place. The smallest button is used, because the widgets are large. Without this
   proof, change nothing.
4. Turn the whole tree, set the root to 951x669, and only then search with
   hit-tests. The search then covers the whole screen, and the hits are turned
   too, also when the hit is a known element far from the point.

This replaces the check that 060 added for a known orientation. The alert has the
root 466x678 as well. The alert check of other iPhones, iPads and the closed Duo
does not change.

## Alternatives

- **Check again after the search.** The search has already used the size of the
  closed screen, and in `landscape-right` it did not find the buttons.
- **Use only the size of the root.** It was enough on all screens that were
  measured, but the second sign costs little and prevents a wrong turn.
- **Ask for the hit-test whenever there are buttons.** The first version did, and
  Notification Center was not turned in `landscape-left`.

## Limits

- A tree with no element at all does not change (lock screen in
  `landscape-right`).
- The app switcher, and Notification Center with a notification in it, were not
  measured.
- A widget of the home screen that has only a small part on the screen is listed,
  and a tap on its number goes to its centre outside the screen.
- On these screens `ui` does not make the deeper read and does not look for
  cut-off elements, as with an alert since 058.
