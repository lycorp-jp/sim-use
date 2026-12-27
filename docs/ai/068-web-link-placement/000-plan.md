# 068 — Web links after scrolling: Plan

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-26 |
| **Related** | [Numbered targets](../017-alias-verification/000-plan.md), [Remote frames](../039-web-page-lost-after-scroll/000-investigation.md) |

## Background

On an iPhone 17 Pro simulator with iOS 27.2, a page of 21-point links
stopped at scrollY 15921. Both the numbered and the label tap on row 775
reported success. The page received two clicks on row 776. The flat tree
already contained the link. No gap in the tree needed a search, so the
remote frame check had no sample from the page.

In a separate WKWebView, move the scroll view to 2296 points, then add
one third of a point. The link height changes from 21 to 21.021. A native
label beside it stays 21 points high. This agrees with the conversion of
a 1000-point reference rectangle to an enclosing integer rectangle in
[WebKit](https://github.com/WebKit/WebKit/blob/007b79b9c1fe687c589d9d7cb47eff51a6b812ee/Source/WebKit/UIProcess/WebPageProxy.cpp#L15165-L15204).
The error grows with document depth. On 26.5 the height changes to 22,
but the error stays below a point. An integer height is not evidence of
this scale error.

## Design

Use the original web frames, including those that need no search. Estimate
the vertical translation at a boundary between links. Check a second
boundary before using the transform. Keep the display and the tap in the
same space, including activation points. Do not change native elements.

If the positions cannot be corrected, keep the existing outline and warn
the caller. Before sending input, find the upper and lower limits of the
selected element. Refuse if either limit or the identity is uncertain.
A point query at the reported centre is not enough: at scrollY 10483 it
returned row 516 and a tap there clicked 517. Do not scroll or replay.

## Verification

Compare the page's click log with each requested target. Check for no
touch on refusal. Include the flat tree, half-row boundaries, rotated
screens, ordinary pages and the integer heights on 26.5. Count extra
reads separately for placement and for one selected target.

## Compatibility

List the targets first. A correction is optional. Check the current web
frames, not the device name, OS version, or scroll depth. When the frames
have no sign of a scale error, use the normal path with no extra requests.
The 1001:1000 ratio is one observed shape, not a condition for safety.
If another ratio appears, keep the positions, warn, and check the selected
control's hit interval without using a scale. A known scene offset still
takes precedence over a page correction.

## Position checks

Use fractional link heights as a warning, not as proof of an offset. A
non-link with both dimensions fractional is not enough by itself. Safari
reports a 384.696 by 8.631 file input on a zoomed page before a scroll.

To recognize uniform zoom, use the web elements of the same process.
Require at least two different widths. Round the horizontal origins and
widths to thousandths and take their greatest common divisor. WebKit
maps integer bounds through a 1000-point reference. Reject an integral
step or one below 100 (the [lower limit for viewport arguments](https://github.com/WebKit/WebKit/blob/007b79b9c1fe687c589d9d7cb47eff51a6b812ee/Source/WebCore/dom/ViewportArguments.cpp#L66-L69)
is 0.1). Every height must fit the horizontal step. Never use a height to
choose that step: a link at x=16.44 with width 32.88 and height 12.36
fits 0.120 even though its actual scales can be 0.411 and 0.412.

A repeated column of that one size is not independent evidence. A link
at half zoom with integer horizontal bounds also needs another element
that shows the half point. A point query can use other web elements in
the same live read. Without that evidence, a hit on a fractional link
requires the full read. Recheck the combined page when the visible list
adds controls. Keep earlier warnings when evidence is incomplete.

Keep native nodes, integer controls and recognized scene translations
on their existing paths. When at least three link rows of one process
show a vertical scale error and no scene offset was found, keep their
frames even if the original corner check failed.
This also lets the visible-element lookup run. An uncorrected frame can
identify an element but cannot authorize input.

For a single column with consistent heights, the measured model is
`reportedY = 1.001 * screenY + offset`. Use the reported height to test
the scale, not to guess the offset. The difference between two edges in
single precision can lose 0.00147 point on the test page. Accept up to
0.002 point, but no more than a quarter of the distance from the integer
height to the scaled height. The two models do not overlap.

1. Hit a link near one third of the screen list. Use the link that answered,
   even if that is the next link. Search downward up to its reported height.
2. Use four points to find a transition to a different link with a shared
   edge. If the first three midpoints stay in the same link, test the end
   instead of the fourth midpoint. At scrollY 11914 all four midpoints
   were inside the same link. The original centres of all 12 missing links
   hit the following link, so the visible list alone did not recover them.
3. Predict an independent edge near two thirds of the list. Require the
   expected link above and a different adjacent link below. The distance
   to either check must exceed half the uncertainty of the first edge.
   Use the same map for frames, activation points and missing controls.

This takes at most seven point queries per full read. It does not include
normal tree recovery, the visible list, or a full read after a numbered
point query. A point query normally makes two requests. A raw read with
`--max-probes 0` does not run the search.

If verification fails, use the original target's identity and frame to
find an interior point. First check the centre and a point on each side
of it. Use a fifth of the height, limited to 2.5 to 5 points. Three hits
on the same element verify at least five points of its interior without
requiring an object in the white space outside. A single hit cannot do
this, especially when the centre is already on a row boundary.

Otherwise, search for the selected control, bracket its hit interval
above and below, refine both boundaries to half a point and check the
midpoint again. A missing response is not an outside hit. Require an
interval at least five points high or refuse the tap. Only the selected
target needs this work.
A cached batch keeps the check with its tree, not a successful hit result.
