# 028 — Small controls in web pages: Plan

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-25 |
| **Primary PRs** | (fill in on merge) |
| **Related** | [016 UI baseline](../016-ui-baseline/000-plan.md) (`icons.html`), [023 deep read](../023-deep-read/000-design.md) |

## Background

Another process owns the elements of a web page, so the accessibility tree of
the app does not have them. `CollapsedChildrenRecovery` finds them with
hit-tests at the points of a grid. A search in a cell stops when its point
returns an element that is already known, so a small control between two points
can stay unknown. On `icons.html` of the baseline, `ui` missed 1 of 35 icons in
a `WKWebView` and 3 in Safari. On real pages it missed links such as the
comment links of Hacker News.

## Goals

- `ui` lists the visible controls of a web page that the search missed, in
  Safari and in each web view, without an option.
- Nothing that `ui` lists today goes away.
- A screen without a web page costs nothing more.

**Non-goals:** missed texts, controls behind a banner (see "Known limits"),
Android, physical devices.

## Design

iOS keeps a flat list of the visible elements of an app, with those of its web
pages: attribute 3015 of the application element. The new step uses it only to
complete the outline.

1. The search with hit-tests runs as before.
2. The step runs only when an element that the search found has the trait
   `WebContent`.
3. `AccessibilityFetcher.visibleWebElements` gets the list and keeps the
   elements that another process owns. One request for each gives its frame and
   its role.
4. `WebControlRecovery.missing` skips texts, and controls whose frame an element
   of the tree already has.
5. A control that remains gets a hit-test at its centre. It is added only when
   the answer has the same frame and process and is not a text, so a control
   behind another one stays out, and also what a changed page has there now.

The added controls are children of the application element and have
`synthesized`, like the others that a hit-test found.

`TranslatorClient` sends the requests. idb has no function that reads such an
attribute, and a client of its own does not share state with the one of idb.

**Cost.** Two requests, one for each visible web element, and one hit-test for
each control that was missed. The number depends on what the screen shows and
not on the length of the page.

**Limit.** At most 500 elements are checked. The densest page that was measured,
Hacker News on a 13-inch iPad, shows 389. When there are more, the output says
so with the advisory `web_element_limit`.

**Off switch.** `--max-probes 0` turns the search off, and this step with it.

## Alternatives & decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Add to the search | Replace the search with the list | The replacement was cheaper on simple pages. On dense pages it cost more, split sentences into fragments, and once lost a button while the page was still opening |
| Attribute 3015, visible elements | Attribute 2095, all elements of the page | On an article with 7,169 elements, 2095 took more than 2 s, and 3015 was empty right after it. 3015 alone took 40 to 75 ms |
| Leave texts out | Add all elements | The list has one element for each part of a sentence, such as a comma between two links |
| One hit-test at the centre | Hit-tests at five points | With five points, links that a banner covers for the most part were added. A tap by reference touches the centre |
| Compare frames | Compare the identity of the elements | Frames are in the outline already; the identity needs one more request for each element |
| On by default | An option | An agent does not know that a control is missing, so it would not use the option |

## Known limits

- WebKit answers a hit-test on an empty part of a banner with the link under it.
  `ui` can list such a link, and a tap on it does not arrive. The search has the
  same fault, and this step can add more such links. The `banner.html` scenes of
  the baseline have these links as known problems.
- In a web view under a navigation bar, 3015 does not have the elements in the
  lowest part of the view, about 100 points. The search still covers that part.
- When a panel of another process, such as a share sheet, reports its frames in
  its own space, the step does not run. The frames of the list and of the outline
  cannot be compared there.
- A page that shows no element to the search does not start the step.

## Verification plan

Unit tests for `WebControlRecovery`. The web scenes of the baseline on iOS 18.5,
26.5 and 27.2, on an iPad and on an iPhone Duo, and one round of the native
scenes, where the number of requests must not change.

## Amendments

### 2026-12-25 — Results

Release builds, before and after the change. The checks of the process and of
the role of a hit-test answer were added in the review, after these runs. With
them, the outline of the icon page was read again on all the systems and devices
below, and Hacker News and Wikipedia on iOS 26.5. All icons were there, and
nothing went away. The taps, the native scenes and the agent runs were not
repeated.

- **Icons and long page of the baseline:** every icon and row is found and every
  tap arrives, in Safari and in a `WKWebView` on an iPhone 17 Pro (iOS 26.5 and
  27.2), in both on iOS 18.5 and an iPad mini (the long page only in the web
  view), and in the web view of an iPhone Duo, where the build before found 31
  of 35 icons. In Safari on the Duo the build before found 27 of 35 and this one
  35. The runner cannot find the marker at the expected scale there, so only the
  outline was compared.
- **Length of the page:** the long page with 1,000 rows needs 176 requests in
  the web view, the icon page 195.
- **`SFSafariViewController`** (full screen, sheet, iPad, Duo) and two web views
  on one screen (iPad, Duo): each had all the icons that were on the screen, and
  nothing went away.
- **Native scenes:** the 16 screens in portrait have the same elements and the same number of
  requests as before. The step does not start.
- **Public pages** on an iPhone 17 Pro, iOS 26.5, median of 3 reads:

  | Page | Elements | Requests | Time |
  | --- | --- | --- | --- |
  | Hacker News | 122 → 150 | 166 → 388 | 696 → 888 ms |
  | Wikipedia, "Cat" | 35 → 40 | 67 → 119 | 509 → 527 ms |
  | BBC News | 20 → 21 | 52 → 67 | 486 → 520 ms |

- **Tokens:** an agent opened the comments of three stories on a copy of the
  Hacker News page and read a number there, four runs with each build. All
  answers were right. The mean was 37,000 tokens with the build before and
  36,600 with this one, which is no difference. The outline of the page is 17%
  larger. The agents took 7 screenshots with the build before and 2 with this
  one.
- **Banner:** `ui` lists links under the empty parts of the banner with both
  builds. On `banner.html` (iPhone 17 Pro, iOS 26.5) there are 3 such links in a
  web view with the build before and 4 with this one. The step adds `link-7`. In
  Safari there are 5 with both builds.
