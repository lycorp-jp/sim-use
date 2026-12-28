# 071 — Popup hides its page in the Android outline: Investigation

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-28 |
| **Related** | [042](../042-android-list-labels/002-fold-ownership.md) (labels stay in their own branch) |

## Problem

While Chrome showed a help bubble, `ui` listed only the bubble. The page behind
it was visible and a tap on it worked, but no selector could find it.

## Causes

1. The bridge sent the page and the bubble, but the renderer printed only the
   popups when it got more than one window. The reason given was that a tap on
   the page would only close the popup.
2. The bridge started at the active window and added its children. When a popup
   has the focus, it is the active window, and its page was never added.

## Evidence

A small app opened each kind of window. Then a tap went to a button of the page
outside the popup. Android 11 (API 30) and Android 16 (API 36) emulators:

| Window | Page in the system's window list | Tap on the page |
| --- | --- | --- |
| `PopupWindow`, no focus | yes | works |
| the same, `isOutsideTouchable` | yes | works, and closes the popup |
| the same, page code uses the touch to close it | yes | only closes the popup |
| `PopupWindow`, focus | no | only closes the popup |
| `PopupWindow`, focus, not touch modal | yes, as its parent | works |
| `PopupMenu` | no | does not reach the page |
| `Dialog` | no | does not reach the page |
| `Dialog`, not touch modal, dimmed | yes, but not as a parent | API 30: works. API 36: nothing |
| the same, not dimmed | yes, but not as a parent | works |

So the system already leaves a page out when a window blocks touches outside
it. When it lists the page, a tap reaches the page. Only the code of the app
can still use that tap for something else.

The help bubble of Chrome 133 (API 36) is the first kind. Its overflow menu is
like `PopupMenu`.

On a phone with Android 15 the bubble of Chrome also had cause 1 only: the
bridge from before this change had sent the page. The menu of a long press on
the tab button is listed with its page, and a tap on the address bar worked.

**LINE was not tested.** The old behaviour was made for the long-press menu of
its chat. That menu is one of the kinds above. If the page is in the list, a
tap can work or can only close the menu, and the window data does not tell
which. The outline says so instead of hiding the page.

## Decisions

| Date | Decision | Why |
| --- | --- | --- |
| 2026-12-28 | Print the page together with its popups. | The system leaves out the pages that a tap cannot reach. |
| 2026-12-28 | Do not print an element with its centre under a higher popup. | A tap goes to the centre and would hit the popup. |
| 2026-12-28 | Popups come first, in a `[Popup …]` region that gives their frames and says that a tap outside may only close the popup or do nothing. | The numbers of the popup's elements stay as they were, and the warning costs one line only while a popup is open. |
| 2026-12-28 | The bridge goes up to the highest listed parent of the active window. The wire format does not change. | An older CLI prints what it did before. A new CLI with an older bridge already fixes cause 1. |
| 2026-12-28 | Do not look for the page of a `Dialog`. | It reports no parent, and the public API has no task id. |

## Effects

- Output for a dialog, a bottom sheet, a focused dropdown, a `PopupMenu` and a
  screen without a popup is the same byte for byte on API 30 and 36.
- The Chrome bubble over example.com: 4 lines before, 27 lines now (60 and 555 tokens, `o200k_base`).
- A label that is in the popup and on the page now matches two elements. The
  selector error lists both with their frames.
- The scroll hint is for a popup that can scroll, or else for the page.
