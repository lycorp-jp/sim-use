# 050 — Bound the hardware keyboard wait

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-25 |
| **Related** | [Hardware keyboard switch](https://github.com/lycorp-jp/sim-use/pull/232) |

## Background

Typing into the address field in Prowl Mirror took around ten seconds
on an iPad mini simulator running iOS 27.2 with the software keyboard
open. Connecting a hardware keyboard took about one millisecond in an
isolated check. The full keyboard and all 26 letters were still visible
after 15 seconds without input. Typing then dismissed the keyboard.

The switch waited for 30 polls separated by 100 ms. Each poll also
fetched the accessibility tree. The reads alone took 3.34 to 4.23 s
in three runs, before counting the pauses and other overhead.

## Design

Use a monotonic deadline after connecting. Include both the pauses
and the reads in the one-second budget. Do not interrupt an active
read. Keep checking input delivery first and send the original keys
once, even if the keyboard never leaves.

## Verification

Use a simulated clock for slow reads and delayed wakeups. Check
case and punctuation on an iPad with the full software keyboard,
compare an iPhone and run the relevant typing tests.

## Decision

The initial proposal kept the nominal three seconds. With the full
English keyboard visible, both an iPad mini and an iPhone 17 Pro
typed `Hello World@1` exactly six times at each of 300 ms, 1 s and
3 s. All 36 final pre-input samples still showed 26 letter keys.
Allow one second to leave headroom above the shortest tested wait.

## Amendments

- [Implementation and simulator results](001-action.md)
