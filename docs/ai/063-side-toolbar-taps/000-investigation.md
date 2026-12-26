# 063 — Web taps beside a vertical toolbar

| | |
| --- | --- |
| **Status** | Implemented; see [action](001-action.md) |
| **Anchor date** | 2026-12-26 |
| **Related** | [Bottom strip](../045-safari-collapsed-bar/001-safari-view-controller.md), [numbered targets](../017-alias-verification/000-plan.md), [settle](../019-action-settle/000-design.md) |

## Reproduction

On iOS 27.2, present an `SFSafariViewController` with 3,000 buttons, each 20 points high.
Log `touchstart`, `click` and scroll position separately. Scroll down, wait for motion to stop,
then tap a button near 65% of the screen height. Compare with a button near 20%.

On the iPhone Duo cover in portrait and both landscape directions, and on the inner display
in both landscape directions, the lower taps all returned success on `cf68321`. The page got
five touches but no clicks. The address text grew from 14 to 20 points each time. The five
upper taps all clicked their targets and the text did not grow. The scroll offset often
changed by 29 points, but not always. The toolbar was on the left in landscape-right on the cover.

The inner display in portrait and an iPhone 17 Pro in landscape delivered all five control
clicks. Their toolbar buttons disappear when the address bar shrinks. The small address
text alone cannot distinguish these screens.

## Decision

Do not hide most of the page. A touch can already submit a form, so do not replay it.
Opening the address bar first worked on three samples, but would change the page before
even a reachable tap and could invalidate the target. Instead compare the live target read
with the last read of a waiting element tap. Report that the input was sent but the
page action is uncertain. Do not infer a miss from a change in layout alone.

## The address can have no identifier

After restarting the same simulator the service still exposed both buttons but
returned a null identifier for the address, open and closed. A rule that required
`URL` missed a label tap and a numbered tap. In both cases the page received
`touchstart` and no `click`. Accept a missing identifier only for a unique native
`GenericElement` with `UpdatesFrequently` and a value above those buttons, from
the same process. Do not match a translated label or trust the value alone.

## When the host is busy

Under load, five of ten lower taps returned success without a click even with
the stable-screen check. Two misses with recorded observations reached the
limit after two reads. The last trees were not recorded. A test with a controlled
clock reproduced the missed warning when only the address height changed, from
14 to 20 points. Both that case and a one-point change reached the limit, so
the deadline itself is not evidence that the bar opened.
