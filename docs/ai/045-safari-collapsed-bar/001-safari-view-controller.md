# 001 — The strip in SFSafariViewController

## Problem

In an `SFSafariViewController` on an iPhone, the toolbar at the bottom goes away
after a scroll, and only a small label stays at the top of the screen. A tap at
the bottom of the page then opens the toolbar, and the command reported success.
The rule for Safari does not apply, because no label is at the bottom.

## Measurements

The page and the taps are the same as in [000](000-investigation.md). Each tap
is sent only after the page reported that the toolbar is collapsed, and the page
reports the place of the click. Left, centre and right give the same edge.

| Device, portrait | First y that the page does not get | Strip |
| --- | --- | --- |
| iPhone 17 Pro, iOS 26.5 | 827 of 874 | 47 |
| iPhone SE (3rd generation), iOS 26.5 | 620 of 667 | 47 |
| iPhone 17, iOS 27.2 | 827 of 874 | 47 |
| iPhone 16 Pro, iOS 18.5 | 826 of 874 | 48 |
| iPhone Duo, open, iOS 27.2 | 904 of 951 | 47 |

- In landscape the toolbar is at the top, and the page gets every touch down to
  10 points from the bottom (iPhone 17 Pro, iOS 26.5; iPhone 17, iOS 27.2).
- On an iPad mini (iOS 26.5, full screen) the toolbar is at the top too, and the
  page gets the touches at the bottom.

Two mistakes to avoid when you measure again. A swipe can fail to collapse the
toolbar, and then the open toolbar takes the tap. And in landscape a build
before 059 can send the tap to the place turned by 180 degrees. An earlier
measurement had both and gave 57 points for iPhone SE and 53 for landscape.

## Decision

Elements of the page whose centre is in the last 48 points of the screen are
left out, with the advisory of 000. This needs no request. A read gives only one
advisory, and in this container each read has the one about remote content. So the
one about the left-out elements comes before that one. No other order changes. All of these must be
true:

- The tree has the label with the identifier `URL`, and it is not a part of the
  page.
- `ShareButton` and `OpenInSafariButton` are not in the tree. The open toolbar
  has both.
- The root of the tree is in portrait and narrower than 700 points. The tree is the
  same in landscape and on an iPad, so only the size tells them apart. The open
  iPhone Duo is 669 points wide, and an iPad mini 744.

## Results

iPhone 17 Pro, iOS 26.5, release builds: `scroll --until` for a row in the strip,
then a tap on its number.

| | Before | After |
| --- | --- | --- |
| The page got the tap | 0 of 4 on main at `c532f97`, all reported success | 5 of 5, one more scroll each |

## Known limits

- In a narrow window on an iPad, the toolbar is at the bottom as on an iPhone.
  `ui` gives the size of the whole screen there and did not list the page, so the
  rule does not apply. The strip was not measured.
- On the iPhone Duo the toolbar can be at the right: closed, and open in landscape.
  Only the address bar at the top collapses then, and the buttons stay in the tree,
  so the rule does not apply. The first tap on most of the page only opens the
  address bar (closed in portrait: the last 470 of 678 points), and the command
  reports success. To leave out so much of the page is not a solution, so this needs
  another change.
- A tap at coordinates is not changed.
