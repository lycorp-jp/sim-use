# 055 — Action log

| | |
| --- | --- |
| **Status** | Android in review |
| **Date** | 2026-12-26 |

The hint is as planned. API 36 emulator, each screen at the top, in the middle
and at the end (Contacts is short: only the top and the end):

- Settings home, Settings all apps, the playground list, Contacts, a page in
  Chrome and the same page in a `WebView` of an app: a hint wherever there was
  more, none at the end.
- The first version gave no hint for the `WebView` of an app, because a second
  `WebView` contains the page. The check now looks inside it.
- Review found two false hints: a page or list that is the whole window skipped
  the rules, because the check began at its children; and an area with a side of
  less than 24 px, which `scroll` refuses. A `HorizontalScrollView` with only
  `forward` does not count. The checks on the emulator were before these fixes;
  the fixes have unit tests.
- The command from the hint moved the content, with and without `--in`.
- New client with the old bridge: hints on web pages only. Old client with the
  new bridge: its output did not change.
- Baseline, 11 Android scenes: 0 worse.

The hint adds 36 bytes, or 57 with `--in` on the screens above.

Not checked: other Android versions, and web pages other than the one test page.
