# 041 — Scroll search deadline

## Outcome

On 2026-12-25 the two platforms began passing the remaining search time
to the existing stability check in [ScrollEngine](../../../Sources/SimUseCore/ScrollEngine.swift).
A search can spend its entire budget waiting for one screen. An in-flight
read that finishes at or after the deadline cannot publish a match.
Once matching starts within the budget, the search returns a valid match
even if local filtering or obstruction checks finish late, so the caller
does not lose a result from a screen that settled in time.
The default 15 s and six swipes are unchanged.

The timeout message describes the current observation only. A swipe
starts a fresh observation, so moving to a new page does not count as
instability. Two successive changes in the same observation suggest that
the caller should wait for motion to stop. Otherwise, a final read that
used at least half the observation time is called out as slow.
The diagnostics use snapshots already read for stability.

## Verification

- The [clock tests](../../../Tests/SimUseCoreTests/ScrollEngineTests.swift)
  reproduced two failures on the original loop. A 4.74 s read after a fast
  screen exhausted the estimate. Two different 1.5 s reads left no time
  for a third one. Both searches now succeed with one swipe. A fast list
  still takes three reads per screen with the test clock.
- On iOS 26.5, the iPhone 17 Pro simulator ran the long Safari page with
  the separate web recovery change at `af7a3cd`. A 60 s search for Icon 60
  with up to nine swipes took five swipes without a rectangle and six
  with `--in 0,110,402,610`. Tapping each returned number produced one
  `icon-60` event. The earlier timeouts in the [plan](000-plan.md)
  used the same web fix and included diagnostic counters. Another run
  with the rectangle already succeeded before the change.
- On an Android 16 emulator the list search found `row_28`. The next
  search found it on the initial screen and sent no swipe.
