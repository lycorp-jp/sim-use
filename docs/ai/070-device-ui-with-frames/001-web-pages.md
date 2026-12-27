# 001 — Elements of web pages that the device does not list

| | |
| --- | --- |
| **Status** | Implemented with [000](000-plan.md) |
| **Anchor date** | 2026-12-27 |
| **Related** | [039](../039-web-page-lost-after-scroll/000-investigation.md) (simulator, a different cause) |

## Problem

`ui` on a device did not list some visible elements of a web page, and listed
others that were not on the screen. In a web view in the lower part of the
screen, all listed elements were wrong, or the page was not in the list at all.

## Cause

iOS selects the elements of a page with a rectangle. The rectangle has the size
of the web view, but starts at the corner of the screen and not at the place of
the web view.

- iPadOS 26.7.4: also in the first read of a new page.
- iOS 27.2.1: the first request for the children after a new page is right, and
  all later ones are wrong. Time, a scroll or a new session does not help.
- A view that starts at the corner has the right list. `SFSafariViewController`
  and Safari have such a view on both devices.
- The simulator (iOS 27.2) did not have this problem in five reads.

The frames of the elements are right, also of those that are not listed.

## Design

`WebPageCorrection` runs after the read of the tree and before the result.

1. For a listed element of a web page it gets the element of the app that shows
   the page (attribute 2011), and the frame of that element. This is the place
   of the web view.
2. A view at the corner of the screen needs no correction.
3. It gets all elements of the page in reading order (attribute 2095).
4. It removes each listed element that is not in the view.
5. It reads the frames of other elements, and adds those that are in the view.
   Only the added elements are read completely.

An element is in the view when more than 2 points of it are inside. This is the
rule of iOS: in the right list of iOS 27.2.1, an element with 3 points in the
view was there, and one with 2 points was not.

A page can also be missing as a whole, alone or beside a listed page. So attribute
5061 gives the scroll views and bars of the app. Each one that is not at the corner,
and is not a page of step 1, is asked for its elements. A page has elements of
another process with the trait `WebContent`. No attribute of the view itself tells
that it shows a page, and a native element can float above it.

These numbers are attributes of iOS, not of the translation framework. The
request is the same that the simulator uses for its flat lists.

### Which frames are read

The search starts at the elements that are level with the view, and at the two
ends of the page, where a fixed bar can be. It goes on in both directions, and
stops when 12 elements in sequence are above or below the view. An element
beside the view, such as a hidden part of a horizontal scroll view, does not
stop it. When no element is level with the view, a binary search finds the
start.

**Limit.** This step sends at most 400 requests in one read, of all kinds and for
all web views together. After it, the elements that it adds are read completely,
with one request for each.

### When the page is not complete

`deviceRead.webPage` in `--json` has the numbers of `added` and `removed`
elements, and `isComplete`. It is absent when nothing was changed. An element that
goes away before it is read completely is not in `added`.

`isComplete` is false, and the output has the advisory `web_page_incomplete`,
when the limit is reached, when an element does not answer, or when a listed
element belongs to no known page. When the correction fails, the result is the list of the
device.

## Cost

iPad Pro 11 (2018), iPadOS 26.7.4, median of 5 commands, in turn with the version
without the correction. The page has 200 buttons and is scrolled.

| Screen | Elements before → after | Requests before + more | Command before → after |
| --- | --- | --- | --- |
| View in the middle | 20, of which 8 visible → 20 | 23 + 69 | 1.0 → 1.6 s |
| View at the right side | 0 → 20 | 3 + 97 | 0.8 → 1.8 s |
| View at the bottom | 16, of which 0 visible → 16 | 19 + 83 | 0.7 → 1.8 s |
| View below a navigation bar | 54, of which 50 visible → 54 | 57 + 61 | 1.2 → 2.2 s |
| Middle, page with 2,000 buttons | 20, of which 8 visible → 20 | 23 + 69 | 1.0 → 4.5 s, one command 15 s |
| View at the corner | no change | 63 + 7 | 1.3 → 1.6 s, one command 6 s |
| Settings, no web page | no change | 40 + 4 | 1.2 → 1.3 s |
| Dense native controls | no change | 93 + 3 | 1.2 → 1.4 s |

iPhone 15 Pro Max, iOS 27.2.1, page with 161 elements: 1.2 to 1.3 s before and
1.2 to 1.5 s after. This was measured before the search was reduced from 24 to 12
elements in sequence, so it had more requests.

The device makes its own copy of the page about 0.75 s after the start of a
session, and answers slowly until it is done. No request stops it. This is why a
page with 2,000 elements takes longer, although the number of requests is the
same.

On the iPad, 150 corrected reads of 50 new pages were all complete and had no wrong
element. 6 of them took 5 to 6 s, the others less than 5 s.

## Limits

- An element that is far from all visible ones in reading order, and not near an
  end of the page, is not found when the device does not list it. An example is a
  fixed box in the middle of a long document.
- Safari lists the elements behind its bars and the status bar, because its web view
  fills the screen. This is the list of the device, and it did not change. The
  device was compared with the report of the page itself, at the top and after a
  swipe: no visible element was missing on the iPhone and on the iPad.

## Decisions

| Decision | Reason |
| --- | --- |
| Ask for the place of the view and select again. | It is the rule of iOS itself, so nothing is guessed. |
| No grid of hit-tests. | It needs 150 to 400 requests, and WebKit answers an empty place with a near element. |
| Do not read all frames of the page. | 4,001 elements took 8 s on the iPhone and 15 s on the iPad. |
| Some small requests also on a screen without a web page. | Without it, a page that is not listed at all stays missing without a word. |
