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

Keep the first check and the offset search. In the existing vote across
other elements, a missing object at the display edge is not the same as
a different object covering the link. For a web link at that edge, check
inside the link horizontally and keep the top and bottom heights. Require
multiple distinct matches, including identity and frame. Do not raise the
probe limit. If useful frames are still lost, show the warning about those
frames instead of the general note about remote content.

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
tree. Check at most five other distinct links of the same process. At each link's
horizontal centre, keep the two original heights. Both hits must agree with the
link's role, label, identifier and frame. At least two links and a majority must
match. The ordinary offset search is still available if this fails.

This replaces, rather than follows, the vote on five other elements. It costs
at most two point queries per link, instead of two plus a possible movement
check. A successful read can now list visible web controls, so count those
requests too. The point-query budget of the grid is unchanged.

## Results

With the same page on iOS 27.2, alternate the original CLI and the change
without moving the page. On the cover in landscape with the toolbar on the
right, the first read went from 0 links to 13, with 68 to 45 point queries.
On the inner display it went from 0 to 20, with 92 to 61 point queries. A tap
by label on the second link produced one touch and one click on each display.
Moving the page 50 px to the right gave the same links with both builds.

After a swipe, an iPhone 17 Pro in portrait also lost the links on some reads.
With the page at rest, four alternating reads gave 0, 24, 0 and 24 links. Each
original read had 17 link labels but no frames. Point queries went from 45
to 30, but total requests went from 47 to 64 as the controls came back.

For short numeric links at the edge, neither build could verify the frames.
The read now reports the missing frames instead of the general note about
content from another process. Do not advise a swipe as a general workaround.
