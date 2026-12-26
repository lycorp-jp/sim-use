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
tree.

A wide link can contain its reported centre even with a real horizontal offset.
In a scene shifted 30 points to the right, the centres of two 100-point links
still hit them. The centre of a 40-point link misses. If that link is 80 points
wide, all three centres hit. In both cases the scene root shows the offset.
When the samples or the flat tree include a non-link from the same process,
leave the correction to the ordinary offset search.

Otherwise, check the centre of the first link, then up to four distinct links,
narrowest first. Check the centre and both original heights on each of those
links. Every hit must match the process, role, label, identifier and frame.
Any miss sends the read to the offset search. Require at least two other links.
This replaces the vote on five other elements, with at most 1 + 4 × 3 point
queries instead of 5 × 3. The grid limit is unchanged. A successful read can
also query visible web controls, so count those requests too.

## Results

With the same page on iOS 27.2, alternate the original CLI and the change
without moving the page. On the cover in landscape with the toolbar on the
right, the first read went from 0 links to 13, with 68 to 52 point queries.
On the inner display it went from 0 to 20, with 92 to 68 point queries. A tap
by label on the second link produced one touch and one click on each display.
On the cover, margins of 4 and 21 px also gave 0 links before the change
and 13 after. With no margin, the total number of requests went from 70 to
76 on the cover and from 94 to 99 on the inner display.

After a swipe, an iPhone 17 Pro in portrait also lost the links on some reads.
Before the offset guard, four alternating reads with the page at rest gave
0, 24, 0 and 24 links. Each original read had 17 link labels but no frames.
After the guard, both builds returned the same number of links on five paired
swipes with no margin. The original build did not lose the links on those
swipes, so the comparison did not reproduce the earlier failure.

For short numeric links at the edge, neither build could verify the frames.
The read now reports the missing frames instead of the general note about
content from another process. Do not advise a swipe as a general workaround.
