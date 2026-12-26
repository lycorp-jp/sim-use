# 034 — Scroll to a visible element — Plan

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-25 |
| **Primary PRs** | (fill in on merge) |
| **Related** | [031 Cut-off elements](../031-cut-off-elements/000-plan.md) |

## Background

Finding a row below the fold takes several swipes and reads. A gesture names
the finger direction, which is the opposite of the direction a reader gives.
An agent also needs to know which numbers still work after the search.

## Goals

- Use reading directions on the iOS Simulator and Android. Scroll once by
  default. With a target, check the first screen and every settled screen.
- Bound the search by time and count. Never repeat an uncertain swipe.
- Give every visible match a usable number. Leave the tap to the caller.

## Design

Share wait selectors, region selection and the loop in SimUseCore. Let each
backend read the same outline as ui and send one visual swipe. Prefer a
foreground list, require an explicit rectangle for competing lists and use
the same rectangle for the stroke and the match. Compare the final screen
with the last published read and save its table once. Keep the old gesture
presets on their fixed paths with a migration warning on stderr.

## Non-goals

No physical iOS support, automatic taps, changes to the Android-specific
scroll verb or new hit-testing policy. The outline can still include an
element that another view covers.

## Alternatives & decisions

| Decision | Options considered | Reason |
| --- | --- | --- |
| Reading direction | A gesture preset or a standalone verb | A reader asks to see content below, which requires moving a finger up. |
| Separate search and tap | Auto-tap or return matches | A caller can inspect duplicates and choose whether to act. |
| Positional checks | Another point query or the visible outline | An iOS point query can still name the row under a bar. The outline already has the evidence for a conservative check. |

## Verification plan

Test selectors, regions, progress, limits, uncertainty, alias publication and
compatibility. Check the returned numbers against app events on both
platforms, including a scrolled sheet and a long page.

## Amendments

- [Implementation and device results](001-action.md)
- [A visible target needs no clear list](002-visible-target.md)
- [Lists in one column are one area](003-joined-lists.md)
- [A target around the rows of a list](004-around-the-list.md)
- [Avoid activating a control during a scroll](005-control-release.md)
