# 045 — Web elements under the collapsed address bar of Safari

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-26 |
| **Related** | [028 Small controls in web pages](../028-web-visible-elements/000-plan.md), [031 Cut-off elements](../031-cut-off-elements/000-plan.md), [034 scroll until](../034-scroll-until/000-plan.md) |

## Problem

After a scroll in Safari on an iPhone, the address bar collapses to a small
label at the bottom. The page is visible around it, and `ui` listed the elements
there. A tap on one of them only opened the bar, and the command reported
success.

## Measurements

A page of links that fill the screen reports each click. A binary search with
taps finds the edge. A miss counts only when it happens twice, because one tap
can get lost on a busy Mac.

| Device, portrait | First y that the page does not get | Top of the label | Distance |
| --- | --- | --- | --- |
| iPhone 17 Pro, iOS 26.5 | 811 of 874 | 837 | 26 |
| iPhone SE (3rd generation), iOS 26.5 | 604 of 667 | 630 | 26 |
| iPhone 17, iOS 27.2 | 811 of 874 | 837 | 26 |
| iPhone 16 Pro, iOS 18.5 | 817 of 874 | 834 | 17 |

- The edge is the same at the left, in the centre and at the right.
- In landscape (iPhone 17, iOS 27.2) the bar goes away completely, and the page
  gets every touch.
- On an iPad mini (iOS 26.5, portrait) the bar is at the top, and the page gets
  the touches at the bottom.
- A hit-test does not show the strip. With the bar collapsed on iPhone 17 (iOS
  27.2), it returns the link of the page at y = 814 and 864, and the label at
  y = 829 and 844. So a check of the target before the tap cannot find this.

## Decision

Elements of the page whose centre is in the strip are left out, as other covered
elements are, and an advisory says why and what to do. `ui`, a tap by label and
`scroll --until` read the same tree, so a search scrolls on until the target is
above the strip. This needs no request.

The collapsed bar is known by its label: the identifier `TabBarItemTitle` on a
plain element in the lower half of the screen. The open bar has it on a text
field. The tree has nothing with the edge of the strip, so it is the top of the
label minus 26 points. On iOS 18 this leaves out up to 9 points too much; one
more scroll lists those elements.

A tap at coordinates is not changed.

## Alternatives

- **List the elements and refuse the tap.** The hit-test cannot tell, so the
  same rule would be necessary, and an agent would get numbers that never work.
- **A fixed distance from the bottom of the screen.** It does not follow the bar.

## Results

On iPhone 17 Pro, iOS 26.5, release builds:

| | Before | After |
| --- | --- | --- |
| `scroll --until` for a row in the strip, then a tap on its number | 0 of 4 taps arrived, all reported success | 4 of 4 arrived |
| "Icon 60" of `long.html`, at most 12 commands | 3 of 5, the others reported a false success | 1 of 5, no false success |
| The same, at most 14 commands | not measured | 5 of 5 |

In the four rounds that ended at 12 commands, the last read listed the target,
and no command was left for the tap. The additional scroll is the cost.

`ios-safari`, `ios-safari-scrolled` and `ios-safari-long`: 0 worse, 0 better.

## Known limits

- `SFSafariViewController` has a strip too: 47 points at the bottom on iPhone 17
  Pro (iOS 26.5) after its toolbar collapsed. It has no element there, so this
  rule does not apply, and it is not fixed here.
- A `WKWebView` has no strip.
- `ui` gives one advisory for a read. On a page with more than 500 visible web
  elements, the advisory about that limit can replace the one about the bar. The
  elements in the strip are left out in any case.
