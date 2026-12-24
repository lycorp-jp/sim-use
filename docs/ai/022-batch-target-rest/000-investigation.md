# 022 — A batch taps in the middle of a transition: Investigation

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-24 |
| **Primary PRs** | (fill in on merge) |
| **Related** | [018 wait](../018-wait-verb/000-design.md), [019 action settle](../019-action-settle/000-design.md) |

## Reproduction

`transition-test` in the playground has a toolbar button at the same place on
each page and lists the buttons that touches reached.

```bash
sim-use ios batch --wait-timeout 5 --ax-cache none \
  --step "tap --label 'Open sheet'" --step "tap --label 'Sheet tool'"
sim-use ios batch --wait-timeout 5 \
  --step "tap --label 'Open detail'" --step "tap --label 'Go back'" --step "tap --label 'Main tool'"
```

The first batch reports success and the page shows `Hits: none`. The second one
sometimes hits `Detail tool`, the button of the page that closes, and reports
success too.

## Root cause

A batch waits for the screen to settle only after its last step. A tap by name
reads the screen, finds its target and touches it at once. The final frames of
a transition are in the accessibility tree from its start, so the target is
found while the screen still moves:

- When a page closes, its button still covers the button of the page below.
  In one recorded run the second touch came 0.47 s after the first one, at
  the correct point (69,822), and the button of the old page received it. The
  new page finished to appear 0.21 s later. All 5 wrong taps came at least
  0.21 s before that moment.
- When a sheet opens, the touch did not reach the window of the app. We think
  that UIKit drops touches during the presentation, but did not prove it.

This is not only a problem of `--wait-timeout`. Each step that reads the
screen after an earlier step has it: with `--ax-cache perStep` or `none`, and
with `perBatch` when the first steps use coordinates.

Separate commands do not show it: `tap --no-wait`, `wait`, then a tap was
correct in 80 of 80 runs, as the start of each command takes long enough.

## Decision

A tap by name that reads the screen after an earlier step sent input needs two
reads, at least 0.5 s apart, that have the target at the same place
(`TargetRest`). When the target does not stop within 3 s, or within
`--wait-timeout` when that is longer, the step fails. No read starts after that
limit, but one that started before it still counts, so that a slow read does not
fail a target at rest. When a tap by name reads the screen after an
earlier step sent input and then does not find its target, or the target does
not rest, the batch drops that snapshot. With `--continue-on-error` the next
step then reads the screen again.

The 0.5 s is `IOSSimWaitCommand.defaultQuiet`, which `wait --stable` and the
settling after an action use. With a `sleep` between the two steps on `main`,
0.2 s was not enough (8 of 16 taps in a sheet hit nothing), and 0.5 s and 0.8 s
were (24 of 24 each).

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Watch the target only | Watch the whole outline, as after an action | An animation or a timer somewhere else must not hold up a batch. |
| Two reads | A hit-test at the target before the touch | It finds the covering button, but in a sheet that opens it would find the new control, and the touch is still lost. |
| Wait only after a read | Wait before each step | A target from the reused snapshot is from before the input. A second read of it is what `perBatch` avoids. |
| Fail when it does not stop | Tap and warn | The tap can hit another control. |

## Results

iPhone 17 Pro, iOS 26.5, release builds, daemon, a test app that logs each
touch. 20 runs for each cell, wrong or lost taps:

| Two steps | `none`, before | `none`, after | `perBatch`, before | `perBatch`, after |
| --- | ---: | ---: | ---: | ---: |
| go back, tap in the toolbar | 1 | 0 | 0 | 0 |
| open a sheet, tap in the toolbar | 20 | 0 | 0 | 0 |
| open a sheet, tap a row | 20 | 0 | 7 | 0 |

With `perBatch` the first try uses the old snapshot and the next read comes one
poll interval later, so fewer taps are too early. The second batch of
[Reproduction](#reproduction) did hit the wrong button with it.

Time of the whole command, with the settling after the last step, median of 10:

| Batch | Before | After |
| --- | ---: | ---: |
| screen at rest, 2 steps, `perBatch` | 2119 ms | 2044 ms |
| screen at rest, 5 steps, `perBatch` | 2543 ms | 2541 ms |
| screen at rest, 2 steps, `perStep` | 2334 ms | 3177 ms |
| screen at rest, 5 steps, `perStep` | 3507 ms | 6659 ms |
| push and tap, `perBatch`, `--wait-timeout 5` | 2962 ms | 3852 ms |
| push and tap, `perStep`, `--wait-timeout 5` | 2750 ms | 3543 ms |

Each step that waits costs about 0.8 s. A batch that taps on one page with the
default snapshot does not wait.

## Known limits

- A transition longer than 0.5 s whose final frames are in the tree from its
  start is still tapped too early.
- A target from the reused `perBatch` snapshot is tapped at its old place, also
  when an earlier step changed the page. That is what the option does.
- `paste --via-menu --target-id` finds its target in its own code and does not
  wait. It checks that the paste arrived.
- Steps with coordinates do not wait.
