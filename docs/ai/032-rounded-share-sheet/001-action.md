# 032 — Finding the edges of a rounded share sheet: Action log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-25 | Reproduced the missing actions with the new reader. Added one more width measurement when the first line is too short and horizontal placement fails. | [Investigation](000-investigation.md) |

## Outcome

A line through the middle can establish the horizontal offset only if its
center hits the same process, the span covers the first line and the width
agrees with the root within two points. The extra probes do not count as
evidence that the original frames were correct. Vertical placement and the
check that a translated control still receives the hit are unchanged.

## Verification

On an iPhone 17 Pro running iOS 26.5, the same open sheet went from no
actions and `remote_frames_unknown` to Copy at (68, 795) and Save to Files.
LLDB recorded the points passed to `RemoteFrameCorrector.isHit` during a
single `ui` read with the daemon off. The first 117 calls matched in order.

| Probe | Before | After |
| --- | ---: | ---: |
| First line at y = 520 | 20 | 20 |
| Top and bottom | 23 | 23 |
| Search for a popover arrow | 74 | 74 |
| Middle at y = 681.32 | 0 | 21 |

The middle takes one probe at the center and ten on each side. The table
counts edge and arrow searches only. It excludes control verification and
the second tree walk after a successful correction.

On both iPhone 17 Pro simulators (iOS 26.5 and 27.2),
`ShareSheetTests/copy` passed in portrait and landscape. Each tap by alias
returned the Copy to Pasteboard activity to the app. On 26.5 the first
`RemoteContentRecoveryTests/describeUIRecoversPicker` run stopped at a
Safari tip before opening the picker. With the tip out of the way the test
passed on both phones in portrait.

Compared `ios-sheet`, `ios-sheet-scrolled` and `ios-popover` before and
after the change. Each phone found 34 of 34 expected elements and delivered
33 of 33 taps to the expected controls in each build. The comparison used
one warm read per scene to check results.

On an iPad mini (A17 Pro, iOS 26.5) both portrait tests passed. Each build
found 35 of 35 expected elements and delivered all 32 taps. Both builds
also listed the same clipped rows, 12–16 on the sheet and 12–15 after
scrolling. The baseline reports the unscrolled row 12 as an unexpected
failure and the other eight as known. This change does not address clipping.

`RemoteFrameCorrectorTests/roundedCorners` models a point query with
both sides inset by 3.5 points at the height of the query. Before the fix it got
`remote_frames_unknown` and no frame. After the fix it got the expected
frame without an advisory.
`make build` and `make test` passed.
