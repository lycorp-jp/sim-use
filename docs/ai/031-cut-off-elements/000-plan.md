# 031 — Elements that a panel cuts off: Plan

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-25 |
| **Primary PRs** | (fill in on merge) |
| **Related** | [016 UI baseline](../016-ui-baseline/000-plan.md) (`sheet`, `sheet-scrolled`), [028 web elements](../028-web-visible-elements/000-plan.md) (attribute 3015, `TranslatorClient`), [030 tree reader](../030-accessibility-tree-reader/000-plan.md) |

## Background

The accessibility tree has every row of a scrolled panel with its full frame,
also the rows that the panel cuts off. On an iPhone such rows are usually
outside the screen, and `ui` does not list them. A sheet on an iPad or an
unfolded iPhone Duo does not reach the edge of the screen. The rows that it cuts
off have a place on the screen there, so `ui` listed them. `tap` reported
success, and the touch arrived at nothing, or at another button: at the top of a
scrolled sheet it was "Cancel".

## Goals

- `ui` does not list a row of a panel or a list when a touch at its centre does
  not arrive at it.
- The output says that something was left out, so an agent knows to scroll.
- A row that a touch reaches stays.

**Non-goals:** the software keyboard, screens with a web page, Android, physical
devices.

## Design

iOS has two flat lists of the elements of an app: attribute 2095 has all of
them in reading order, and 3015 has the visible ones. After the tree is
complete, `AccessibilityFetcher.cutOffElements` reads both.

1. `CutOffElements.find` starts where a visible and another element are next to
   each other, and goes away from the visible one. It reads the frame of each
   element and does a hit-test at its centre, where a tap by reference touches
   it. It stops at the first element outside the screen.
2. When the first element is on the screen, it also goes the other way, until an
   element gets its touch. This finds a visible row whose centre is behind a
   bar.
3. An element is cut off when the hit-test does not return it. An element whose
   centre is outside the screen, or that touches the area of the software
   keyboard, is not checked.
4. `CutOffElements.remove` takes the leaf with the same frame, label and
   identifier out of the tree. When more leaves match than elements were found,
   as with two buttons on top of each other, they all stay.
5. When it removed something, the output has the advisory `cut_off_elements`
   with the number of elements.

**Cost.** On a native screen where everything is visible, each read has three
more requests, the frontmost app and the two lists, which take about 18 ms. Around a cut-off row, one request for the frame and one
for the hit-test of each checked element: 18 to 21 in all for a sheet with 30
rows on an iPad mini.

The time for the two lists grows with the number of elements. On an iPad mini
(iOS 26.5, median of 5) it was 19 ms for 91 elements, the densest native scene
of the baseline, 57 ms for 500, 134 ms for 1,000 and 412 ms for 3,000. So a tree
with more than 500 leaves is not checked.

**Errors.** The requests run in `AccessibilityRead.requests` (see 030). When the
service does not answer, the whole read fails. After another error, the tree
stays as it is.

**Off switch.** `--max-probes 0` turns the step off.

## Alternatives & decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Hit-test each suspect | Remove all that 3015 does not have | 3015 leaves out rows of which a part shows at the edge of the screen, and a tap reaches them |
| Remove a row whose centre is covered | List it, because a part of it shows | A tap on it arrives at another button. After a scroll it is in the outline |
| Say how many are missing | Remove them silently | An agent must know that there is more to scroll to |
| Start where the lists differ | Check every element that is not visible | A long list costs no more than a short one |
| Leave out screens with a web page | Check them too | 2095 takes more than 2 s on a long page |

## Known limits

- A hit-test can return a row that is just outside the panel. On an iPad, row 15
  of the scrolled sheet above the top edge answers itself, so `ui` lists it. The
  baseline has it as a known problem.
- A suggestion above the keyboard can have its centre behind the button that
  shows more suggestions. It stays in the outline.
- A panel on a screen with a web page, or with more than 500 elements, can still
  list rows that it cuts off.
- When a panel of another process reports its frames in its own space, the step
  does not run, as in 028.

## Verification plan

Unit tests for `CutOffElements`. The sheet scenes of the baseline on an iPad mini
and an iPhone Duo, and the outline of all native scenes before and after on both
and on an iPhone.

## Amendments

### 2026-12-25 — Results

Release builds, before and after the change, on an iPad mini (iOS 26.5), an
iPhone Duo (iOS 27.2) and an iPhone 17 Pro (iOS 26.5).

- **Sheets of the baseline:** every row that the scenes expect is found, and
  every tap arrives. Cut-off rows are gone, except row 15 on the iPad.

  | Scene | Left out: iPad | Duo | iPhone |
  | --- | --- | --- | --- |
  | `sheet` | 6 | 0 | 0 |
  | `sheet-scrolled` | 6 | 2 | 3 |

- **Requests of one read for this step:** 18 and 21 on the iPad, 5 and 11 on the
  Duo, for the two scenes.
- **All 16 native scenes on the three devices:** nothing else went away, except
  elements behind a navigation bar in `images-scrolled` (2 on the iPad, 3 on the
  iPhone) and `dense-controls-scrolled` (5 on the iPhone). The scenes do not
  expect any of them, and all 53 taps on the rest of those two scenes arrive on
  the iPhone.
- **Keyboard:** the outline of `sheet-keyboard` with a Chinese keyboard on the
  iPad is the same, with all suggestions.
