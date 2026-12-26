# 002 — Links against a screen edge

On iOS 27.2, a fresh Safari view on the iPhone Duo cover in landscape
showed 13 links. `ui` kept none. The recovered tree still had nine labels,
but the remote frame check removed their frames. The first and last reads
were the same, even after 16 seconds. A scroll helped on the cover, but
not on the inner display in landscape.

The page had no margin. For five different links at x = 0, the top left
check at x = 2 found no object. The centre and bottom right gave the
original link and frame. Farther right, WebKit gave the same link outside
its frame. Moving the page content 50 points to the right made all five
corner checks pass and all 13 links appear. Waiting or changing the depth
of the read did not help.

Keep the original checks, including the checks for other elements and for
movement. A short link can reach the edge while the other links have enough
margin to confirm the reported frames. In a test with 19 grid hits, retaining
those checks kept all 19 frames with the original 28 point queries. Skipping
them lost all 19 frames after 53 queries.

Do not use an empty corner to skip the offset search. Only reconsider a
missing frame if the search found no offset. If useful frames are still lost,
show the warning about those frames instead of the general recovery note.

## Small margins and the probe budget

On the same cover, hit-tests at y = 82 and 202 returned no object at x = 23
and the expected link at x = 24. The ordinary check is two points inside the
link. With a 21 px margin it missed; with 22 px it found the link. This is not
a cutoff for the whole read. At 12 and 20 px, the search did not need the same
frame correction and the page appeared even before the change.

Do not copy this device's cutoff into the check. Only try the alternative if a
corner with no object is closer to the screen edge than to the horizontal centre
of a web link. Keep the original check for a hit on another element. The search
can hit just one or two links at the bottom, so include links in the flat remote
tree.

A wide link can contain its reported centre even with a real horizontal offset.
In a scene shifted 30 points to the right, the centres of two 100-point links
still hit them. The centre of a 40-point link misses. If that link is 80 points
wide, all three centres hit. In both cases the scene root shows the offset.
The grid can miss the root, and a grid point inside both the true and reported
frames can hide a misplaced narrow link. The offset search must run even when
all of the centres match. If it finds an offset that it cannot confirm, do not
use the inset check to override its decision.

When the ordinary fallback would remove the frames, exclude mixed scenes.
A non-link from the same process, even one found during the search, can be
the scene root. Take candidates from the initial grid and the flat tree, not
from the extra points used to find the edges. Include hits inside a reported
frame. Check the centre of the first link, then up to four other distinct links,
narrowest first. Check the centre and both original heights on each of those
links. Every hit must match the process, role, label, identifier and frame.
Require at least two other links. A miss leaves the frames unknown.

The original vote on five other elements and the grid limit are unchanged.
Only the fallback adds up to 1 + 4 × 3 point queries. The unit fixture checks
both this bound and the total: 70 probes on the left, 76 on the right, including
19 grid probes and the offset search. Each of the six original checks reaches
the second corner for links on the right. A successful read can also query visible
web controls, so count those requests too.

## Results

In a separate comparison with the original corrector, 105 sets of frames
matched: 34 nonzero offsets with three layouts each, and three regression
cases. With the inset check before the offset search, 17 cases were wrong.

On iOS 27.2, compare the original CLI, the version that checks the inset
first, and the version that searches for an offset first. Do not move the
page between reads. With the toolbar on the right and no page margin:

| Display | Links | Point queries | Total requests |
| --- | --- | --- | --- |
| Cover | 0 → 13 → 13 | 68 → 52 → 85 | 70 → 76 → 109 |
| Inner | 0 → 20 → 20 | 92 → 68 → 112 | 94 → 99 → 143 |

On the cover, margins of 4 and 21 px also gave 0 links before the change
and 13 after. A tap by label on the second link produced one touch and one
click on each display.

The three builds made the same number of tree, point and other requests on
the cover with margins of 22 px (2/45/22) and 50 px (2/7/22), and on the
native Playground tap screen (1/17/3). When only Line 10 started at the edge,
all three builds found it and the other 12 links (2/8/22). When only Line 3
started at the edge, none of the three listed it (2/7/22).

In this comparison, the extra requests were on pages where the original
build listed no links. After a swipe on the
inner display, all three builds lost all 14 sampled link frames. The final build
made one extra point query and reported the missing frames.

Replay the page at scroll positions 1311 and 1191. The grid point (240, 660)
found Line 64 and Line 60, respectively. Each link reported (0, 660, 89, 20).
The display height was 669. A hit at y = 668 found the link, but its centre
(44.5, 670) returned no object. The original search found no offset. A version
that did not verify the first centre listed 22 links at both positions. The
first centre check rejected both pages, regardless of the search order.

On the iPhone 17 Pro in portrait, an earlier version recovered the links
after a swipe once. The original build did not lose them again in the
comparison after the first offset revision.

For short numeric links at the edge, neither build could verify the frames.
The read now reports the missing frames instead of the general note about
content from another process. Do not advise a swipe as a general workaround.
