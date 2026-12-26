# 051 — Sheet toolbar recovery: Action log

## Outcome (2026-12-25)

`CollapsedChildrenRecovery` in `Sources/iOSSimBackend/A11y/AccessibilityFetcher.swift`
looks for one empty, wide, scrollable group with an identifier next to a
`PopoverDismissRegion` in the same application. The group must be inside
the dismiss region. Without a unique candidate the grid keeps its full
budget. A zero budget still disables the search.

Reserve at most three probes from that budget. After the grid search, look
one bar height in from each side and at the centre. Skip positions already
covered by the expected role. Only add a button at a side or a heading at
the centre if its process matches, its frame contains the probe point and
the bar contains the frame. Use the same identity set as the grid.

## Verification

With Xcode 27.2 and Device Hub closed, compare `c766fb8` with this change
on iOS 27.2. Use the sample from #187. For the last two rows, replace the
body button with a text field and use `.presentationDetents([.height(386)])`.
Read the same app instance with both release binaries. Count simulator
point requests for one `ui --json`, including failed requests and queries
outside the grid, such as orientation checks. The grid and toolbar share
the 300-probe limit, not every part of the read.

| Scene | Before | After | Added to the outline |
| --- | ---: | ---: | --- |
| Duo inner, landscape-left | 300 | 300 | Cancel, title, Save |
| Duo inner, portrait | 300 | 297 | None |
| Duo cover, landscape-right | 300 | 299 | None |
| iPhone 18 Pro, standard sheet | 88 | 88 | None |
| iPhone 18 Pro, short sheet | 303 | 301 | Cancel |
| Same, keyboard visible | 303 | 301 | Cancel |

All previous entries kept their roles, labels and frames. With the daemon,
open each sheet twice. Run `tap --label Cancel` on the first presentation
and `tap --label Save` on the second. A new read showed the root screen
after all 12 taps.

## Limits

A different toolbar layout can put a control outside these sample points.
An ambiguous bar or a hit that fails validation does not trigger a wider
search. The last three grid probes can be unavailable on a matching sheet.
