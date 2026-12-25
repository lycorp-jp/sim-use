# 041 — One deadline for scroll searches

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-25 |
| **Related** | [034 Scroll to a visible element](../034-scroll-until/000-plan.md) |

## Background

A search with a 60 s budget stopped after 18.36 s on a long Safari page.
The second swipe had two reads but no confirmed stable screen. In another
run with an explicit rectangle the first read after swipe seven took
4.74 s. The command stopped after 48.19 s without a second read.

The [original loop](../034-scroll-until/001-action.md) gave each swipe
the larger of 3 s and twice the last read plus the quiet interval, capped
by the remaining time. A stationary screen cannot predict how long the
next read will take during motion or how many reads will agree.

## Goals

Let the caller control the total search time. Keep the same stability
checks and never repeat an uncertain swipe or publish late matches.

## Design

Give each observation the time left until the search deadline. End it as
soon as the existing stability check succeeds. Report the last read time
and distinguish repeated screen changes from a slow read when there is
evidence for either.

## Alternatives and non-goals

A larger multiplier would still let a fast first screen cut off a slow
second one. A changing screen may now consume the full budget. Keep the
old window for a single swipe without a target. Leave other verbs alone.

## Verification plan

Use a fake clock for sudden slowdowns, changing screens, shared time limits,
late matches and ordinary read counts. Check the long Safari page with
and without a rectangle and the Android list with a resource ID.

## Amendments

[Implementation and test results](001-action.md)
