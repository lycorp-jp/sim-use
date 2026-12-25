# 020 — A tap on a switch row does not turn the switch: Investigation

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-23 |
| **Primary PRs** | (fill in on merge) |
| **Related** | [016 baseline](../016-ui-baseline/000-plan.md), [017 alias verification](../017-alias-verification/000-plan.md) |

## Reproduction

iOS 27.2 simulator, Settings → General → Keyboard. `sim-use tap @N` on a row
with a switch reports success and the switch does not turn. The same holds for
`--label` and `--id`. `sim-use tap --point 340,497` on the switch itself turns
it, but not each time.

## Two causes

**The point.** UIKit merges the title and the switch of a row into one
accessibility element whose frame is the whole row. sim-use touched the centre
of that frame, between the title and the switch. A finger there does not turn
the switch either: only the switch answers.

**The time.** sim-use sent the touch down and the touch up as one combined
HID event. A `UISwitch` ignores most of those. Flip rate on one switch row,
touched on the switch, on a Mac that also ran other builds:

| Hold | Flips |
| --- | --- |
| none (combined event) | 4 of 28 |
| 10 ms | 27 of 27 |
| 20 ms | 28 of 28 |
| 30 ms | 28 of 28 |
| 50 ms | 27 of 28 |

The skill and the help of `tap` already had the advice `--duration 0.05` for
switches. It covers the time only, and an agent must know it.

## Decision

1. **Touch the activation point.** Each accessibility element has an
   activation point: the place that VoiceOver touches on a double tap. A row
   with a switch reports a point on the switch (x = 336.5 in a row from 36 to
   366), and other elements report their centre. idb does not read this
   attribute, so `patches/idb/activation-point.patch` adds the key
   `activation_point` and sim-use requests it for full reads.
   - It is used only when it is inside the frame of the element, with the
     right and bottom edge excluded, because those can belong to the next
     element; the rounded point of the alias cache is checked again. (0, 0) is
     never used: a row off the screen reports it, also when its frame holds
     the origin. An element from a point probe has no value.
   - The outline entry and the alias cache keep the centre and get the
     optional `touch`, present only when it is more than one point from the
     centre.
   - A target with a `touch` skips the point probe of
     [017](../017-alias-verification/000-plan.md) and takes the full read. The
     probe proves the centre only and a point read has no activation point, so
     a row that became narrower around the same centre passed the probe and
     was touched at the old place, outside the row. A target without `touch`
     keeps the probe.
   - A frame that [the share sheet correction](../../../Sources/iOSSimBackend/A11y/RemoteFrameCorrector.swift)
     moves takes its activation point with it.
   - Only `tap` uses it: `tap @N`, `#N`, `--label`, `--id`, with any
     `--duration`, and the tap step of a batch. `long-press` and the menu press
     of `paste --target-id` go through the same resolver and keep the centre.
     `--point` does not change.
2. **Hold a tap for 30 ms by default.** A tap without `--duration` is one
   HID event that holds a delay of 30 ms between down and up, also in a batch,
   where the step stays one event that merges with its neighbours.
   `--duration 0` gives the combined event without a hold, and a positive
   `--duration` is down, sleep, up as before. 30 ms is three times the shortest
   hold that worked.
   - The first version sent the default hold as two events with a sleep
     between them. The first tap after the daemon started or after a reboot
     of the simulator then failed (`HIDRebootRecoveryTests`, and 2 of the
     misses in the table above): the first event is lost while the transport
     connects again. One event does not have this problem.

## Rejected

- **A point from the role**, such as the right end of a `CheckBox` row. It is
  wrong in a right-to-left layout and in a custom row.
- **The accessibility press action** in place of a touch. It is not the input
  that a user gives, and a control that draws itself can ignore it. It stays a
  possible fallback for a row that an app toggles only for VoiceOver without an
  activation point on the switch. No such row was available to test.

## Results

- Settings switch row with `tap @N`: 30 of 30 with the new default, the first
  tap after a daemon start included; 0 of 15 with `--duration 0`.
- A React Native `Switch` (63 × 28 pt, activation point at the centre): 4 of 4
  with the new default, 1 of 6 with `--duration 0`. Its cause was the time only.
- Baseline scene `ios-dense-controls`, three runs: the known `false-tap` of
  `switch` did not occur, so the entry is removed from `scenes.json`.
- A full read takes the same time within the noise of the measurement.

## Open

- `long-press`, `paste`, `swipe` and the physical iOS backend use the centre, on purpose for the first two: a long press on a row is not a press on its switch.
- The paste suite needs a simulator in English: it finds the edit menu by its
  English labels. On a simulator in Chinese it fails with and without this
  change.

## Amendments

- Updated 2026-12-25: sim-use reads the activation point with its own request, and `activation-point.patch` is gone — see [030](../030-accessibility-tree-reader/000-plan.md)
