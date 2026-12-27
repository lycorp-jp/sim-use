# 069 — Web links with an unreachable centre

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-27 | Reproduced missing links and refused taps on a scaled form. Added bounded checks inside each link. | [Plan](000-plan.md) |

## Outcome (as of 2026-12-27)

In `Sources/iOSSimBackend/A11y/`, `AccessibilityFetcher` reads link
identity and web traits in the existing visible list request. `WebControlRecovery`
can try four points in a named link if its centre returns no object.
A different object stops the search. The read stores a `WebLinkInterior`
for a recovered link. The outline still uses the original link bounds.

`WebTargetCheck` verifies the point again for a number, a label or
a batch step. It also handles an empty centre when it checks a link
already on a page with uncertain positions. The same process, role,
name, identifier and raw frame must match at three points. A selection
by value also checks the value. If only one side matches, one more
probe can extend that side. The tap goes to the middle verified point.
If the four extra probes cannot prove the interval, the command fails
before sending input.

## Verification

`make build` and `make test` passed. The latter ran 409 XCTest cases
and 2,186 Swift Testing cases. The first new test for an existing link
failed on the baseline before implementation.

The baseline was `2d5d0eb` from #321. On an iPhone 17 Pro simulator
with iOS 27.2, open a local copy of the Debian bug form in
`SFSafariViewController`. Collapse the toolbar with a swipe. Set
`scrollY` at each position in the table. Keep the viewport at
602 × 1179 CSS pixels, scale 0.667774. Count named links fully visible
above the bottom 55 points of the web view. Each appearance counts once.

Use `SIM_USE_STATS=1 sim-use ui --json --no-raw --device <UDID>`.
Stop the daemon of that device before switching binaries. Check the
page's click target and href after each input.

| CSS scrollY | Baseline | With change | Point reads before | Point reads after |
| ---: | ---: | ---: | ---: | ---: |
| 3002 | 7/7 | 7/7 | 9 | 9 |
| 3252 | 21/23 | 23/23 | 65 | 71 |
| 3259 | 20/23 | 23/23 | 22 | 28 |
| 3340 | 28/32 | 32/32 | 82 | 86 |

- Number and label taps each reached the nine restored links and Home
  at 3252. Two taps in one batch with `--ax-cache perBatch` also matched.
- Two adjacent About links sent clicks with the expected URLs in
  portrait and landscape. In portrait, Go was entirely covered.
  It had no number. A label tap failed without a touch.
- On two desktop layouts, the page entries and request counts matched.
  Point reads for the outline, number and label were 78/80/78 on the
  first page and 77/79/77 on the second.
- A synthetic 20-row page used 30 and 46 point reads. Text and JSON
  both kept the existing advisory and reported the incomplete search.

The first full test run exposed an old count in
`Tests/BatchAXCacheTests.swift`. A missing centre on a web link now
allows two empty alternatives before the remaining budget is too
small for a three-point check. The test checks these three probes per
step and one tree read for both steps. A native link or a non-link
does not get the extra search.

## Deviations from plan

None.

## Open questions

In a separate run concurrent with the unit tests, the page received
19 of 20 clicks. At 3340, a label tap sent a touch to About but no
click followed. The preceding number tap and six isolated label taps
at the same point each produced the correct click. The cause is unknown.

An unscaled synthetic page had a link entirely inside the host strip.
A query outside the link still returned it. The grid listed it, and the
page did not require a position check. Both versions reported a successful
label tap at the centre. The page received no touch. We have no example
from a real site. Checking all existing links would add requests on
ordinary pages.
