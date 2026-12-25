# 056 — Status bar verification

[IOSSimDescribeUICommand](../../../Sources/iOSSimBackend/Verbs/IOSSimDescribeUICommand.swift)
opts in for full text reads. [OutlineFormatter](../../../Sources/iOSSimBackend/Normalizer/OutlineFormatter.swift)
has both the original accessibility traits and the final numbers. It applies
[StatusLine](../../../Sources/iOSSimBackend/Normalizer/StatusLine.swift) when
grouping the text into regions. This leaves the original source indices,
entries, lists and selector cache intact.

A status item must carry the system trait. The summary requires passive
leaves on one horizontal strip and a small, fully visible
icon in the right half.
A vertical strip, a lone item or an absent status bar produces no summary.
A clock can sort into a side region even though it shares the row with
the battery. The formatter removes individual numbers from the printed
regions so controls in between survive. The orientation warning stays
visible if the screen calibration is uncertain.

An empty island is recognized by the observed English and Simplified
Chinese labels and its traits. Other island labels remain separate.
Only information present in the original outline is available. For
example, after scrolling Settings on the test device, the raw tree
contained no status items on either build.

## Comparing reads

The release builds used the same iPhone 17 Pro simulator (iOS 27.2)
and the per-device daemon, starting a new daemon for each build while
keeping each page open. The reference was b01e11c. Counts use
`o200k_base` for the full text including advisories. The last two columns
are the tree and point reads reported by `SIM_USE_STATS=1` on the paired
JSON reads. They were the same on both builds.

| Screen | Before | After | Trees | Points |
| --- | ---: | ---: | ---: | ---: |
| Settings | 575 | 490 | 1 | 22 |
| New contact | 378 | 378 | 1 | 32 |
| Dense controls | 2218 | 2133 | 3 | 24 |
| Sheet | 790 | 705 | 1 | 53 |
| Alert | 321 | 236 | 1 | 63 |
| Safari page | 747 | 662 | 1 | 107 |
| Safari icons | 1095 | 1010 | 1 | 152 |
| Total | 6124 | 5614 | 9 | 453 |

All seven JSON responses agreed after ignoring the snapshot identifier
and the order of the traits. The six pages with a status bar each saved
194 bytes. The new contact form had none.

## Tap verification

On a local Safari page scrolled down by 100 points, each of `tap @5`,
`tap --label Cellular` and `tap --id '3 of 3 Wi-Fi bars'` restored the
first link and moved the second from y=34 to y=134. Each attempt started
from the same scroll position. The separate `tap @6` on the Safari
breadcrumb returned to SimUsePlayground. A point query at the battery
still reported the individual item.

| iOS baseline | Coverage | Found | Taps |
| --- | --- | ---: | ---: |
| ios-dense-controls-scrolled | Aliases after scrolling | 60/60 | 45/45 |
| ios-sheet | Modal controls | 16/16 | 15/15 |
| ios-safari-icons | Small web targets near system controls | 35/35 | 35/35 |

Each scene used one cold and one warm read. There were no false taps
or wrong targets. The Safari capture placed the clock in Top. An earlier
capture placed it in Leading at `@37`. The unit test
`clockInAnotherRegionDoesNotHideInterveningButtons` covers that layout.

The iPad, Duo and landscape checks used recorded
trees from the 18 side bar fixtures. Only the two iPhone portrait
fixtures with a matching row changed. The fixed five-item example
in [StatusBarOutlineTests](../../../Tests/StatusBarOutlineTests.swift)
went from 336 to 142 bytes. The existing 706-byte UI budget is unchanged.
