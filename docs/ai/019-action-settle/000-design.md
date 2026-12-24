# 019 — Actions wait for the screen and report what changed: Design

| | |
| --- | --- |
| **Status** | Implemented on both platforms; in review |
| **Anchor date** | 2026-12-23 |
| **Primary PRs** | [#220](https://github.com/lycorp-jp/sim-use/pull/220) |
| **Related** | [018-wait-verb](../018-wait-verb/000-design.md), [013-type-stdin](../013-type-stdin/), [016-ui-baseline](../016-ui-baseline/000-plan.md) |

## Problem

An action prints that it was sent and nothing else. The agent then has to
read the whole screen again to learn what happened, and on Android that read
can come too early: `tap` returns in about 0.12 s and a `ui` right after it
printed the old screen with no warning (see 018). `wait` lets a careful agent
avoid this, but only if it knows what to wait for and remembers to do it.

Three different results look the same today:

- the action was sent and the screen changed,
- the action was sent and nothing visible happened,
- the action was sent and nobody knows what happened.

## Decision

After an action is sent, the command watches the outline until it stops
changing and compares it with the last read the agent made. A small
difference is printed as change lines. When more than 20 lines changed, or
another app is in front, the command prints the new screen as `ui` would
instead: the lines would repeat a screen that is gone, and the agent would
need a `ui` anyway. This is the default on both platforms. `--no-wait` gives
the old behaviour.

### Outcomes

| Outcome | Meaning |
| --- | --- |
| `changed` | The screen came to rest and differs from the last read. |
| `no_change` | The screen came to rest and equals the last read. |
| `no_baseline` | The screen came to rest, and there was no earlier read to compare with. |
| `not_settled` | The outline was still changing at the limit. |
| `unknown` | The action was sent, and reading the screen afterwards failed. |

Every outcome starts with `sent`, because the action was sent in all of them.
A failed read after the action is a result, not an error: the command exits 0
and does not send the action again. The text tells the agent not to repeat
the action before it has read the screen.

`no_change` does not claim that the action had no effect. The outline does
not show everything, and a result can arrive after the quiet time. The text
says so and points to `wait`.

`no_baseline` is its own outcome and is not reported as `no_change`: with
nothing to compare, "no change" would be a statement without evidence.

### What it is compared with

The baseline is the last read the agent made, which is what the alias cache
holds. The cache keeps a fingerprint of each value and not the value, so this
change writes no field content to disk that was not there before (a field
without a label already had its content stored as the label); a changed value is printed
with its new text only. It is taken before the action is sent and does not move while the
command watches the screen. The agent's picture of the screen comes from that
read, so the differences are what it needs to bring its picture up to date.

This is not "the instant before the action". Something that changed between
the agent's last read and the action shows up as a change too. The text says
"compared with your last read" for that reason, and `--json` carries the
snapshot id of the baseline and of the result.

### How two reads are compared

`OutlineDiff` pairs the elements of two reads in four passes, each on what
the earlier passes left: identical content; the same identifier and role,
when no other element of either read has that identifier; the same role and
label, nearest first; the same role and frame. The last two do not pair
elements whose identifiers differ, and the last one does not pair elements
that share their identifier with others. A pair keeps its number (see Numbers), so a pair has to
be the same element and not only a likely one: a button with another
identifier at the place of an old one is another button, and rows that
share an identifier are told apart by their text and not by their order. A pair from the
first pass is unchanged, a pair from the later passes is `changed`, and what
is left is `added` or `removed`. The identifier comes before the label so
that a renamed button with a stable identifier is one change. Two buttons
with the same content that swap places produce no difference. That is the same limit as in the numbered tap:
two reads with the same content cannot be told apart.

### Numbers

A number never changes its meaning between two `ui`. Decided with onevcat
after the first trials: with the numbers of the new read, a row that came in
at the top moved every number below it, and a number the agent held then
named another element. The tap verification of 017 could not catch that,
because it checks against the table the action had just written. In the
`ios-reorder-by-tap` scene of the baseline set, 4 of 6 taps with numbers from
before the reordering hit another button and reported success.

- With change lines, an element that is on both screens keeps its `@N`. A new
  element gets a number above every number of the last read. The number of
  an element that went away is not given to another one.
- With the whole screen the rule is the same, with one difference. A pair
  that `OutlineDiff` made only by role and place is an element with a new
  text on a screen that changed in a few places, and another element at the
  same place on a new screen. So there it counts as new. A list that was
  scrolled keeps the numbers of the rows that stayed; a page that replaced
  another keeps those of the status bar and little else. An old number then
  names the same element or nothing, and a command that uses it fails
  instead of touching an element of the new screen.
- When another app is in front, every element is new.
- Only `ui` counts from 1 again. The table an action writes carries the
  highest number given since then (`highestNumber`), so that the number of
  an element that went away is not given again by a later action, also after
  another app was in front.
- The tap verification of 017 compares the cached read with a fresh one
  without `@N`: the cache has the numbers that were printed, and a fresh
  read counts from 1.

The table that is written is the last read under the printed numbers, and
the printed screen is the text of `ui` with the numbers replaced at the start
of each element line.

The row alias `#N` is the place in a list and not a name, so it follows the
screen: after a row came, went or moved, `#N` counts the rows as they are
now. The change lines print it beside `@N`, and one line says that an earlier
`#N` can name another row. Keeping the old `#N` would make it say something
false; refusing every `#N` until the next `ui` would take back the read the
action saves, in the most common small change of a list.

Numbers are given only when all of this holds: the screen settled, the text
was not withheld, the screen is not an emptied one (see below), and the alias
cache was written. Only the last, stable read writes the cache and the
snapshot id; the reads in between do not touch it. In every other case no
number is given and the text asks for a new `ui` before a number is used. A
screen that did not come to rest is printed with its counts only: in the
trials its lines described the middle of a page transition (the old rows at
x = -105). A removed element keeps its old number in the line, because it is
the only name the agent has for it.

The numbers of an action are not in reading order and grow with every
action (@73 after six actions in one trial). That is the price of a number
that does not change its meaning; `ui` counts from 1 again.

### An emptied screen

An app that starts shows a screen without content for a moment, and that
screen can rest longer than the quiet time. Found by hand on the iOS
Simulator: a tap on the Settings icon of the home screen reported `-14`,
settled, with numbers, before Settings drew anything. So a screen that lost
more than half of the last read and has no new or changed element is not
taken as the result: it is watched until it changes or the limit is over,
and the screen that follows is judged the same way. No read starts after
the limit. When it stays like that, the outcome is `changed` with `emptied`
set, no numbers are given, and the text says that the screen may still be
loading. A popup that closes and takes half of the read or less with it
settles as before. One that takes more than half looks like an app that
starts: the command then waits until the limit and gives no numbers, which
costs time and a `ui`, not a wrong result.

### Text input

After `type` and `paste` the command reports only the outcome and the counts.
The changed lines are withheld, in the text output, in `--json` and in logs,
so that the typed text or its echo in a field does not come back (013). A
`batch` with a `type`, `paste`, `key`, `key-sequence` or `key-combo` step is
treated the same way: a key types a character and a combination can paste.

### Limits

The watch ends after 3 s. The quiet time is the one `wait --stable` uses
(0.5 s).

A screen that shows no change at all is watched for at least 1 s before the
action is reported as `no_change`. On the Android 16 emulator the first
change after a tap that opens a page came 0.23 to 0.39 s after the tap
returned, and later on a device that had just booted; with the quiet time
alone the command reported `no_change` and the page opened afterwards. A
change that was seen needs only the quiet time after it, so the extra time
is paid only by actions without a visible effect. At most 20 change lines are printed; when
the difference is larger the new screen is printed in their place. A new
screen is the usual reason, and the removed lines of the old one are of no
use to the agent.

In a `batch` only the last step is observed.

`touch` is not observed. With `--down` or `--up` alone it is half of an
action, and the screen in between is not a result. `key`, `key-combo` and
`key-sequence` on their own are not observed either in this change.

## Alternatives not taken

- **Print the whole outline after each action.** AXe does this. It costs the
  most tokens exactly where the agent needs the least, and in our runs the
  screen it printed was the middle of the transition. We print it only when
  most of the screen changed, and only the screen that came to rest.
- **Compare with a read made just before the action.** It costs one more
  read per action (about 0.7 s on iOS) and answers a question the agent did
  not ask: its own picture is from its last read.
- **Version the references and refuse old ones.** agent-device does this. It
  catches "this is an old read" and not "the screen changed by itself"; the
  numbered tap already verifies the target against the live screen.
- **Opt in with a flag.** An agent that does not know about the stale read
  will not ask for the flag.

## Known limits

- Everything `--stable` cannot see (018) applies: a change that starts after
  the quiet time, animations that change no outline entry.
- Each action takes longer: at least the quiet time and two reads, on iOS
  about 1.5 s. The added time per action is to be measured before the pull
  request is opened.
- Two elements with the same content that swap places produce no difference.
- **With `--no-wait`, or when the screen changes by itself, a read can list
  elements of two screens.** Measured on one iPhone 17 Pro simulator (iOS 26.5)
  with one small test app. A read counts when it has a name that only the old
  screen has and one that only the new screen has. The places of the elements
  were not checked:

  | Before the `ui` | Reads with elements of two screens |
  | --- | --- |
  | An action with the default wait | 0 of 60 |
  | An action with `--no-wait`, then `wait --label` for an element of the new screen | 0 of 40 |
  | An action with `--no-wait` (daemon) | 39 of 180 |
  | The screen changed by itself, at a random moment (daemon) | 35 of 180 |
  | The same, a new process for each read | 33 of 180 |

  The reads of the last three rows were made during a change on purpose, so
  these are not error rates of normal use. There are two causes. The tree is of
  the old screen and the hit-tests that follow meet the new one, or the tree
  that the system gives has both screens. A faster read helps only with the
  first.

  In 36 trials with reads taken during a transition, 25 taps reached the
  intended element, 7 were refused, and 4 reads did not list the target.

  The advice is to `wait` before the read (which condition: see the next
  point). A second read of the tree to find a
  change costs about 30 ms (estimated from the recorded times, not built) and
  would warn all the time on a page with a timer. A wait in each `ui` costs at
  least 0.5 s.
- **A long page animation can be reported as settled too early.** The
  list of elements can stand still during the animation, so the quiet time
  passes and the result has elements of both pages. Measured on one iPhone
  simulator (iOS 27.2) with one small test app and the default wait of `tap`:
  animations up to 1 s gave the right page in 10 of 10 runs each; 1.5 s and 2 s
  gave a wrong one in 6 of 6 each, 4 s in 10 of 10. A page that starts to
  open 1.5 s after the tap was reported as `no change` in 10 of 10.

  What helps is to wait for the old page to go away. Right reads after `tap`
  with its default wait, one `wait` and `ui`, 6 runs each:

  | Page change | `--stable` | An element of the new page appears | An element of the old page goes away |
  | --- | --- | --- | --- |
  | Animation of 1.5 s | 6 | 6 | 6 |
  | Animation of 2.5 s | 6 | 0 | 6 |
  | Animation of 4 s | 0 | 0 | 6 |
  | Starts after 1.5 s, system animation (0.5 s) | 6 | 4 | 6 |

  All wrong reads had elements of both pages. In the first row the animation was
  almost over when `tap` returned, so it does not tell the three apart. The
  advice to wait in the same way after `--no-wait` follows from these results;
  it was not measured. The default times stay as they are, because a longer
  quiet time would make every action slower.

## Tests

- `Tests/SimUseCoreTests/OutlineDiffTests.swift`: pairing, duplicates,
  the old number of each element that stayed, the line limit.
- `Tests/SimUseCoreTests/ActionSettleTests.swift`: each outcome on a fake
  clock, a result that arrives after the quiet time, a read that fails after
  the action (read once, no resend), withheld text, no numbers when not
  settled, numbers that stay and are not given again, the whole screen for a
  large change and for another app, row aliases that follow the screen.
- To be added with the commands: E2E on both platforms (among them a button
  that appears one second after the tap), and the
  `android-transition` scene of the baseline set as acceptance (the old build
  read the old screen in 6 of 10 runs).
