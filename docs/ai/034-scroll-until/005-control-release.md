# 034/005 — Avoid activating a control during a scroll

On an iOS 27.2 iPhone 17 Pro simulator a SwiftUI stack showed three
52-point navigation links starting at y = 168. The outline looked like
a list. A scroll from y = 285 to 207 opened the third link. A search
could then send its next swipe on the detail page. The app received
the full movement, including the release at y = 207.

In 80 strokes on this stack, all 47 that ended inside or up to 70 points
past the starting link activated it. None of the 33 ending farther away
did. Moving 115 points from y = 318 still opened the link. A minimum
length alone cannot protect the user. Changing the speed did not prevent
activation either. A scroll view with the same three visible rows did
scroll with the original stroke.

Check each proposed simulator stroke against the current outline before
sending it. Prefer the original start. Allow 80 points beyond the far
edge of every control under the finger, with 12 points left inside the
area when extending. If there is no room, use the nearest static text or
heading along the same line. Require the new start to lie inside
the text frame and outside every control frame expanded by 8 points
on all sides. Leave at least 24 points for the swipe. A gap
between rows may not receive a scroll. If neither option works, fail
with `scroll_region` before sending that swipe. Keep `scroll_obscured` for
an unsafe short correction. A zero-swipe match needs no check.

The check runs after [row selection](003-joined-lists.md). It uses the
current outline without another read. Android leaves the role set empty.

## Verification

Replaying `scroll down` on [185 saved outlines](../../../Tests/Fixtures/scroll-pages.json)
kept 163 strokes and 10 previous errors, extended 2 strokes, moved no
starts and refused 10 more strokes. The original screenshots show menus
and action sheets on those 10 pages. This replay checks geometry only.

On the simulator, both a heading and a text label in a 152-point scroll
view allowed a swipe from y = 310 to 252. The view moved 48 points in
each case. An empty gap in the same position did not qualify. In a view
with two buttons 8 points apart, a manual swipe scrolled 66 points. With scrolling
disabled, the same gesture opened the second row. The command refused
both strokes.

## Limits

The margin is an empirical precaution. An accessibility frame can differ
from the hit area and a custom gesture can act on touch-down. A short
scroll view filled with buttons can also be refused.
