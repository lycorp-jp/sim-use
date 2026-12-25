# 058 — System alerts on a landscape screen: Input pages

## Problem (2026-12-26)

The check for an alert could accept a landscape input page. On such a page a
custom keyboard has its frames on the portrait axes, and the rest of the page
has correct frames. If the only text is narrow, for example `$`, every text is
taller than wide, and the hit-test on a key confirms the key's raw frame. The
whole page was then turned: an edited field at `(20,94 200x36)` moved to
`(1003,20 36x200)`.

This was found in review with a constructed tree. It has not been seen in a
real app.

## Change

`PortraitAxesAlert` leaves out a page that is being edited and has Undo and
Redo stacked on one vertical line. An alert has no edited field with these two
buttons. The test runs after the test of the texts and before the hit-test, so
ordinary pages pay nothing.

The condition is in `LandscapeInputEditor`, which returns the frame of the
edited field, so that other code for such keyboards can use the same one.

## Limit

A keyboard on the portrait axes without Undo and Redo, on a page where all
texts are narrow, can still be mistaken for an alert.
