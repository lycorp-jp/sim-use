# 039 — A web page without elements after a scroll: Action log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-25 | More than one element is checked before the frames of a process are given up, and a page that moved is read once more. | [Investigation](000-investigation.md) |

## Verification

iPhone 17 Pro, iOS 26.5, release build, daemon off:

| Case | `9e4122d` | Now |
| --- | --- | --- |
| `long.html`, `ui` 0.8 s after the finger is lifted: page lost | 7 of 8 | 0 of 11 |
| The same reads: elements listed twice | — | 0 |
| The same reads: time | 2.6 to 3.0 s | 4.1 to 5.3 s |
| `long.html`, 4 s after the finger is lifted | 0 of 9 lost | 0 of 7 lost, 2.4 to 2.7 s |
| `ios-safari-scrolled` (new scene): links found | 0 of 15 | 15 of 15, and 15 of 15 taps arrive |

The first read of each run is at the top of the page and shorter; its time is
left out. The scene `ios-safari-scrolled` was used with the daemon.

The scenes `ios-web-view`, `ios-safari`, `ios-safari-icons`, `ios-safari-long`,
`ios-safari-banner`, `ios-sheet` and `ios-popover` gave the same problems and
operations before and after: `compare` says 0 worse, 0 better.

`ShareSheetTests/copy` and
`RemoteContentRecoveryTests/describeUIRecoversPicker` pass, so the real share
sheet and document picker still get their offset.

Hit-tests, from the unit tests: none more when the first element fits. When it
does not, at most 1 for the first element and 3 for each of the five others.

Not checked on a device: an iPad and iOS 27.2.
