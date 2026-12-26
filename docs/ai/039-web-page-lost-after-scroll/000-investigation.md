# 039 — A web page without elements after a scroll

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-25 |
| **Related** | [016 baseline](../016-ui-baseline/000-plan.md), [032 share sheet](../032-rounded-share-sheet/000-investigation.md) |

## Problem

After a scroll in Safari, `ui` can list only the bars of the browser, with the
advisory that the other elements belong to another process. On main `9e4122d`,
iPhone 17 Pro, iOS 26.5, `long.html` of the baseline, daemon off:

| Read | Page lost |
| --- | --- |
| 0.8 s after the finger is lifted | 15 of 19 |
| 4 s after the finger is lifted | 0 of 9 |

A page at rest can also be lost, and then a later read does not help.

## Cause

Another process draws the page. `RemoteFrameCorrector` must know whether the
frames of such a process are right. It took the smallest element that did not
contain its probed point, and tested whether that one fills its frame. If not,
it looked for an offset, and then counted the probed points inside the frames.
That count is no evidence for a web page: WebKit answers a hit-test on an empty
place with the nearest link, so most points are outside. All frames were removed.

The one element can fail although all frames are right:

1. **It is under the status bar.** A hit-test at its frame finds the clock. On
   one page all 11 other links that were tested filled their frames. Whether a
   page is lost depends on which label is the narrowest and where it is.
2. **The page still moves.** The element has another frame at the second
   hit-test, so it is taken for another element.

The first reports named a fixed banner as the condition. That is wrong: the
page is lost at the same scroll position without the banner.

## Decision

- The first element fits: nothing changes, and there are no more probes.
- An element has moved since its hit-test: read the content again, once.
- Otherwise test up to five more of the smallest elements. The frames are right
  if at least two fit, and most of them. An element does not count when another
  process is found at its frame.
- If they do not fit, the search for the offset is as before.

A majority is necessary because a wrong answer here sends a tap to a wrong
place. One element that fits by chance must not be enough: WebKit answers with
the nearest link, so a lone link can fill a frame that is off by 18 points. A
page that shows only one more small element can therefore still be lost.

**Rejected:** to accept a moving page with fresh frames for the check only. It
kept the page, but the result had old frames: one icon was listed at five
places. The second read costs time, only while a page moves.

- Updated 2026-12-26: [Web links against a screen edge](002-edge-links.md).
