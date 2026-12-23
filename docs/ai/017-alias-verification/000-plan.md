# 017 — Verify numbered targets before pressing: Plan

| | |
| --- | --- |
| **Status** | Implemented, see [verification results](001-action.md) |
| **Anchor date** | 2026-12-23 |
| **Primary PRs** | (fill in on merge) |
| **Related** | [016 baseline](../016-ui-baseline/000-plan.md), [010 routing](../010-display-routing/000-plan.md) |

## Background

On iOS Simulator and Android, swapping two Save buttons after `ui` made
`tap @N` activate the other button. Both commands reported success. The
cached center describes the previous screen, even when the app has moved.

## Goals

- Verify `@N`, `#N` and `#N@M` before tap and long-press. Follow identifiable
  controls, allow stationary repeats and reject uncertain changes before input.
- Preserve the last user-visible numbering during internal reads. Add a
  `snapshotId` to full JSON reads without changing text or alias grammar.
- Leave explicit coordinates, live selectors, physical iOS, the bridge,
  post-action checks and waiting outside this change.

## Design

`OutlineCache` records application identity, identifiers and original tree
order alongside the existing rendered geometry. A fresh UUID identifies the
read, independently of the cache format. Bare numbers always refer to the
latest full user read. They cannot name an older read after another `ui`.

A shared verifier compares the foreground app and checks an identifier
unique in both observations, requiring the same role and name. Without
a unique identifier, it checks for a unique role and nonempty name. A different ID
must not inherit the target just because the label matches. For indistinguishable
siblings compare the entire matching group's frames in traversal order,
before visual sorting. Reject changed groups with a bounded candidate list
and instructions to read again. Never retry a gesture.

The simulator uses the calibrated `ui --point` path first for unique targets,
then a full outline on mismatch. Android uses a fresh bridge tree. Both use
the current center and keep private observations off disk. The point check
cannot discover new duplicates elsewhere. Two controls that expose identical
attributes and are returned in screen order even after swapping are
observationally indistinguishable. The UI can change between verification
and dispatch. Neither API supports an atomic check and press.

## Alternatives & decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Match before dispatch | Time limit, cached pixel, live verification | Even a recent read can be stale. |
| Repeated labels | Always reject, compare sets, compare sequences | Repeated controls are common. Sorting by position hides swaps. |
| Simulator cost | Always render, hit-test then render if needed | Hit-testing reuses routing and skips the full recovery grid on a match. |

## Verification plan

Run matcher and renderer tests, `make build`, `make test` and affected E2E
suites. Compare stationary and swapped controls on both platforms using the
fixture's own hit record. Measure end-to-end command latency on matching
and fallback paths. No paid model evaluation.

## Amendments

On 2026-12-23 the simulator returned two same-name controls in screen
order both before and after a swap. Comparing only the group missed the
swap. Require the rest of the visible outline to match as well, including
state tags, source indices and region headers. Ignore a time-shaped static label at the
top of the simulator screen. This can reject a stationary button when an
unrelated label changes. Re-read to confirm the new context. A swap that
leaves every observed field identical is still undetectable.
