# 023 — Read the deeper tree of a test client: Design

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-24 |
| **Primary PRs** | (fill in on merge) |
| **Related** | [021 platform element store](../021-platform-element-store/000-investigation.md), [016 baseline](../016-ui-baseline/000-plan.md) |

## Problem

`ui` misses elements that are on the screen: the places on a map, the segments
of a segmented control, the links in a text, the days and the header of a date
picker, the buttons in an element that React Native makes for a card. The app
does not put them in the tree that sim-use reads. The hit-tests that
complete the tree find some of them, but not all.

An app gives a deeper tree to a test client. The accessibility request has the
property `clientType`, and with the value 4 the app answers as it answers
XCTest. That tree has the elements above.

It cannot replace the normal tree:

- It also has elements that a sheet, an alert or a menu covers.
- It has containers and texts that repeat a control.
- It is slower to read.

## Decision

sim-use reads the normal tree first. When that tree shows a sign that the
deeper one has more, sim-use reads the deeper one too, and adds each element
that is new and that a hit-test finds on the screen.

`--deep-read auto|on|off` on `ui`, `wait`, `tap` and `ios batch` selects this:

| Value | The deeper tree is read |
| --- | --- |
| `auto` (default) | when the normal tree has one of the signs below |
| `on` | always |
| `off` | never |

`tap`, `wait` and `batch` without the option use the value of the last `ui`.
The reads after an action, which compare the screen with the last `ui`, always
use that value. A step of a batch cannot have its own, because the steps can
share one read. With another value, an action would report elements as new or
gone that only the other way to read has. `long-press` has no option and uses
the value of the last `ui` as well.

### The signs

| Name | The normal tree has | Found on |
| --- | --- | --- |
| `map` | an element with the trait Map | Maps, iPhone |
| `date` | an adjustable button, and below it two rows or more of buttons that fill seven columns | date picker |
| `tab` | an `AXTabGroup` without children | segmented control |
| `generic` | an `AXGenericElement` with a name and without children | React Native |
| `fallback` | a search field, and a scrollable group without children | Maps, iPad |

For `generic`, a name of zero-width spaces only (U+200B) counts as empty, and
one of U+001C to U+001F does not. The script that the rules were validated with
has these the other way round; none of the screens below has such a name.

They use roles, traits and frames, and no text, so the language does not
matter. They are read from the tree as the app gave it, before any hit-test.

The rules were made with the trees of 43 screens: playground and system apps on
iPhone, iPhone Duo and iPad with iOS 26.5 and 27, six reads each. All six reads
of a screen gave the same signs.

| | Screens |
| --- | --- |
| The deeper tree has more, and a sign is there | 8 |
| The deeper tree has more, and no sign is there | 0 |
| A sign is there, and the deeper tree has no more | 2 |
| Neither | 33 |

The two wrong ones are Settings on iPad (`fallback`) and the scrolled page
"Dense Controls" of the playground (`tab`). A wrong sign makes the read slower
and changes nothing in the result. The rules were chosen on these screens, so
the numbers do not say how often a sign is wrong in other apps.

**Not a sign:** the decorative images of the playground page "Images". The
deeper tree has 10 of them, and 11 at the end of the page, that the normal one
does not have. They have no use for a tap, so no rule looks for them, and `on`
lists them.

### One read

1. Read the normal tree. Look for the signs.
2. As a test client, read the deeper tree, completely.
3. Still as a test client, do a hit-test at the centre of each named element
   that the normal tree does not have. Keep it when the hit is the element, a
   part of it, or the control that it is a part of.
4. Read the normal tree again. When the screen changed in between, add nothing.
   It also changed when a sheet, or a new element at the centre of one of the
   elements to add, is in the new tree.
5. Do the normal hit-tests on the tree of step 4.
6. Add the elements of step 3 that step 5 did not find. Each one goes below the
   nearest control that has it in the deeper tree ([001](001-parts-of-a-control.md)).

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Hit-tests only after the deeper tree is complete | At the same time | While the app answers a test client, a hit-test can return a covered element. |
| Read the normal tree again (step 4) | Compare the two different trees only | A sheet can open between step 1 and step 2 and leave the old screen in the tree. The elements of the sheet are then new, and the hit-tests find them. |
| Trees one after the other | At the same time | Two trees at the same time crashed in 5 of 120 new processes, see [021](../021-platform-element-store/000-investigation.md). |
| No deep read when the app gave an empty tree | Also there | The elements on such a screen belong to another process, and the recovery of remote content (#64) finds them. |
| Keep the normal result when the deep read fails | Fail the command | The normal tree is complete and correct without it. |

Two trees are of the same screen when at least half of the named elements of the
normal one are in the other. On iOS 26.5, the deeper tree of a Settings page can
have the row of each switch and not the switch. Such a row counts as the switch
when it has the same identifier, is around it and has the same centre. This is
only for the comparison of steps 1 and 2. The two normal trees of steps 1 and 4
both have the switch. It adds nothing to the result.

When the screen changed in step 4, the result is the tree of step 4: it shows
the newer screen.

### After an action

An action reads the screen until it rests, and compares it with the last `ui`.
With a deep read in each round, a tap by name on a page with a sign took 0.9 s
more than with `off` (Settings on iPad). So the rounds are not all the same:

1. The first read is a normal one. A screen never counts as at rest after one
   read.
2. The second read is a deep one. When its normal elements equal those of the
   first read, and the quiet time is over, the watch ends with it.
3. When the screen moved, normal reads follow. After two equal ones comes the
   next deep read. The last read of a screen at rest is always a deep one.

Only the elements that a normal read finds decide whether the screen rests. When
it does not come to rest, the last read can be a normal one, and the elements
that only a deep read finds are then left out of the comparison. For this, they
have the mark `deep` in the alias cache and in `data.entries`.

It was also tried to make only normal reads and one deep read more at the end.
That was slower, because it is one read more.

### Before a tap

- `tap @N`: a hit-test at the old place checks the target. It needs no deep read.
  When it does not confirm the target, a complete read decides: only that one
  can find a second element with the same name. When the screen changes during
  that read, the tap is refused.
- `tap --label` and the other selectors, and `wait`: always complete reads. The
  target can be an element that only a deep read finds. When a normal read finds
  one match, a second one with the same name can be in the deeper tree, and the
  tap must then fail as ambiguous.

### Output

`ui` prints a line below the header only when a deep read ran:

```
App: SimUsePlayground  402x874
Deep read: tab; 5 elements confirmed
```

"Confirmed" counts step 3. The normal hit-tests find some of the same
elements, so the outline does not have that many more entries than with `off`.
When the screen changed in step 4 the line says "nothing added, the screen
changed during the read".

`--json` always has `data.deepRead` with `mode`, `signals`, `outcome`
(`not_read`, `read`, `screen_changed` or `failed`) and `confirmed`. An element
that only the deep read found has `"deep": true` in `data.entries`. The signs
are there with `off` too. `SIM_USE_PERF=1` prints the same as one line.

## When a sign changes

iOS can change the tree of a system control in any version. No command fails
then: `ui` misses elements again, or a page becomes slower to read. Two test
suites look at it:

- `DeepReadTriggerTests` runs with `swift test`. It has the structure of the 43
  screens, without any text, and the signs of each. It finds a change in the
  rules, and cannot find a change in iOS.
- `DeepReadTests` needs a simulator. It opens the pages that the rules are for,
  the known wrong one and one without a sign, and compares the signs. On the
  playground pages it also checks that the deep read finds elements that the
  normal read misses. It is part of the full E2E run. Run it on an iPhone and
  on an iPad before a release and when the version of Xcode or of the iOS
  runtime changes.

When `DeepReadTests` fails, the message has the page, the old signs and the new
ones. Compare `ui --deep-read off` with `ui --deep-read on` on that page:

| The deeper tree has more | The signs | Do |
| --- | --- | --- |
| yes | are gone | Find the new structure in `--json` (`data.raw`), change the rule, and add the tree to the fixtures. |
| no | are new | A page became slower. Make the rule narrower if that is easy, or else change the expected value of the page. |
| no | are the same | The normal read finds the elements now. Remove the rule when that is so on all iOS versions that sim-use supports. |
