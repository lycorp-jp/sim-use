# 011.007 — Paste into a field of a web page

Updated 2026-12-24: The full tree can contain a field without its frame. See
[008-unplaced-web-field.md](008-unplaced-web-field.md).

## Context

`paste` failed each time in a field of a `WKWebView` page and in Safari, with
"The iOS edit menu did not become ready". `type` can send only the characters
of a US keyboard, so there was no way to enter other text in a web page.

## Evidence

iPhone 17 Pro simulator, iOS 26.5, in a `WKWebView` and in Safari:

- The Application key (101) opens the edit menu of a UIKit field. A web field
  ignores it, with the software keyboard and with a hardware keyboard.
- Cmd+V inserted the text with a hardware keyboard, and in 0 of 8 attempts with
  the software keyboard. This agrees with the finding for native fields.
- A touch opens the menu when the caret does not move. In an empty field, that
  is the first touch. In a field with text, the first touch can place the
  caret, and the second one at the same point opens the menu. One more touch
  closes it.
- This menu is a callout: an anonymous `Group` of `StaticText` elements with the
  `MenuItem` trait. It has no `Menu` role and no dismissal control, so 006
  refused it, and `--via-menu` failed too.
- The tree without probes contains the callout but no web content. The focused
  field is only in the full tree, with the `WebContent` and `IsEditing` traits.
- In a `WKWebView`, an open callout hides the fields near it from the full tree
  too. A query at a point still returns the field, its focus and its value. In
  Safari the full tree keeps the field.

iPhone 17 and iPhone 17 Pro simulators, iOS 27.2, in English and Chinese:

- The items of the callout have no group around them. They are direct children
  of the application, still with the `MenuItem` trait.
- With an open callout, the orientation probes took portrait for upside down,
  so the next tap went to the opposite point of the screen. A probe between the
  buttons of the toolbar returned a button beside it, and a probe of a blank
  part of the page returned the nearest field. The frame of that field also
  covered the menu item that was probed, which looked like a proof.

## Decisions

| Decision | Reason |
| --- | --- |
| Accept an anonymous group as a menu when each child has the `MenuItem` trait and none has `WebContent`, and one label is an editing action | UIKit sets this trait on its own callout. A web page can ask for the menu item role, but its elements have `WebContent`. The provenance rules of 006 for modal menus do not change. |
| Also accept items without a group in an application or a window, one menu for each row | iOS 27 gives them no other common parent. The items of one bar are in one row, and two bars stay ambiguous. |
| An orientation that is not the first choice needs a second probe when the hit was not the probed element | The hit-test can return the nearest element instead of nothing. If the hit of the second probe is the probed element or a part of it, and covers the expected point, the first choice wins. The probe limit does not change. Portrait still needs one probe. |
| Open the menu with a touch only for a focused web field | Native fields keep the Application key, which preserves the caret. |
| Refuse default paste when the web field has text, or its value is unknown | The touch moves the caret, so the text could go to a wrong position while the command reports success. The error names `--replace` and `--via-menu`. A password field is in this group. |
| Wait for the menu after each touch, for `--menu-timeout` | Another touch closes a menu that is late. |
| Recognize the callout only after the focused field is confirmed to be a web field | A long press opens the same callout in a native field. The native path must not change: it does not use, wait for or dismiss a callout. |
| If the full tree has no focused web field, query a few points below and above an open callout | Otherwise `--via-menu`, and `--replace` with an open menu, take a web field for a native one and fail. |
| After a press on an explicit target, stop if the focused web field is not at that point | The press can miss and leave the focus in another field, which `--replace` would overwrite. The keyboard can also move the page, and the two cases look the same. The error asks for a new reading. |
| Two callouts at the same time are ambiguous and give no action | Select All and Paste could come from the menus of different fields. |
| Do not dismiss a callout before the preparation of `--replace` or `--via-menu` | It does not cover the app, and Escape does not close it. The next touch replaces it. |
| No Cmd+V when a hardware keyboard is connected | A second delivery path that works in one keyboard mode only. |

## Limits

- Default paste in a web field with text is an error, not an insertion at the
  caret.
- In a web field, an existing callout is used as it is, also with text, because no
  touch is necessary then.
- `--via-menu` on a web field that the keyboard then moves is an error. A retry
  at the new position works, because the keyboard is already open.
