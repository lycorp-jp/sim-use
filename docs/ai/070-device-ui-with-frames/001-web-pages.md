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
2. A view at the corner of the screen needs no correction, so its page is not asked
   for all elements. See "Large pages".
3. For any other view it gets all elements of the page in reading order (attribute 2095).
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

### Large pages

The device makes its own copy of the page (see "Cost"), and a request for all elements
waits for this copy. On the article "iPad" of the English Wikipedia, `axauditd`
crashes while it makes the copy. The crash is in
`axTreeDumpGenerateNextSetOfElementAttrsOnMainThread`: the service logs an element that
it cannot create, and the text for the log needs the queue that it already holds. This
is a fault of iOS (iPadOS 26.7.4), and no request prevents it.

The first version asked for all elements also at the corner, only to know which listed
elements are in the page. So a page in Safari that crashes the service was always
reported as not complete, and `scroll`, `type` and `paste` refused it. After some
crashes, iOS did not start the service again for some minutes, and no command could
read the screen.

Now a page at the corner needs one small request in its place: the view of the last
listed element of a web page.

- It is the same view as that of the first one: all elements between them are in this
  view, because iOS lists the elements of a page in sequence. The views of attribute
  5061 are still checked, so another page in the list is still corrected.
- It is a different view, or there is no answer: the page is asked for all elements, as
  before.

The sequence was measured on the iPad with two or three web views at one time: one
below the other, side by side, and one in front of the other, in both orders. In the 6
of 13 arrangements where the device listed two pages, the elements of each page were one
block. If iOS lists the elements of a second page between those of the page at the
corner, and also does not give this second view in attribute 5061, the read does not
notice that the second page is wrong. This was not seen.

A page that is not at the corner still needs all elements. If the service crashes there,
the page is not complete.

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

**After the change for large pages** (iPad Pro 11, iPadOS 26.7.4, both versions in turn):

| Screen | Requests of this step before → after | Command before → after |
| --- | --- | --- |
| Safari: 5 usual pages, 24 to 128 elements, one of them also after a scroll | 5 → 5 | no clear difference |
| Safari: article "iPad" of the English Wikipedia, 156 to 159 elements | not complete → 5 | 15.7 to 20.4 s → 9.5 to 10.4 s |

The elements and their frames were the same in both versions on the usual pages, and
in the 13 arrangements of web views.

On the article "iPad", 10 reads in 5 rounds, each round after a tap, were all complete
and the service did not crash. With the version before, the service crashed at the
second read, and did not answer for about 4 minutes. Other commands on this page, with
the change:

- `type` and `paste` send their input. Before, both stopped with `web_page_incomplete`.
- `scroll` is not stopped by an incomplete page. But one read takes 8 to 9 s, so
  `scroll down --in` scrolled and then ended with `scroll_timeout`. Without `--in` it
  sent nothing, because a swipe could activate a control (`scroll_region`). The hint of `scroll_timeout` and of `scroll_read` now gives `sim-use swipe`
  and a screenshot as the other way.

This change was not measured on an iPhone.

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
