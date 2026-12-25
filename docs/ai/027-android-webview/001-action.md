# 027 — Android WebView results

## Outcome

On 2026-12-25, `AndroidDescribeUICommand` started to poll only for
an explicit UI read. The renderer checks the node behind the single
visible WebView entry before it reports an empty container. Even a child
that the renderer omits ends the polls. A different foreground package
or WebView frame also ends them. Each read replaces the whole observation.
Only the last one supplies the result and the alias cache.

The renderer tracks WebView ancestry through sorting and folding. It
prints hints on unnamed web text fields. The tap advice refers to the
number at the start of the line because an action can renumber it.

## Verification

Use the [reproduction](000-investigation.md#reproduction) on an Android 16
emulator with WebView 133.0.6943.137 and bridge 0.16.2. Set
`SIM_USE_STATS=1` and call only the first command on each fresh page.
Alternate `ui` with `android ui` and cycle the delay before the command
through 0, 1 and 2 seconds.

| First command | Fresh pages | Both inputs present | Polls per command | Tree reads per command |
| --- | ---: | ---: | ---: | ---: |
| `ui` | 9 | 9 | 1 | 2 |
| `android ui` | 9 | 9 | 1 | 2 |

All 18 results showed both hints. The cached snapshot ID and alias
numbers matched the JSON result in each case. The page received a tap
on each field by number and the exact input from `type` for both
`plain text 123` and `héllo 世界 😀`. For the Unicode `paste` check, the
bridge wrote the text to the clipboard. Android blocked the bridge from
reading it back for verification, so the bridge stopped before pasting.

The [two web scenes](../../../e2e/baseline/README.md) ran with the
unchanged scoring rules. Each warm read fetched one tree.

| Scene | Found | Named | Taps | Input |
| --- | ---: | ---: | ---: | ---: |
| `android-web-view` | 22/22 | 20/22 | 16/16 | 1/2 |
| `android-web-view-icons` | 35/35 | 35/35 | 35/35 | — |

The first run exited with 1. It could now reach both inputs. Its Unicode
test used `paste`, so it reported `input-failed` with
`clipboard_write_failed`. The separate `type` check above does not
change that score. Neither hint matched `tap --label`.

Replaying those results with the updated known problems leaves the
input score at 1/2. Only `clipboard_write_failed` counts as a known
input failure. A missing field on a fresh page is now a regression. Both earlier
runs and the new run recorded one duplicate each for `terms` and `privacy`
and none for either field.

The Android device cases passed when run one at a time with
`./scripts/test-runner-android.sh -t`. A combined filter had started four
suites on the same emulator at once. They changed one another's screens.

| Case | Coverage |
| --- | --- |
| `AndroidDescribeUITests/listAliasResolvesRow` | List numbering and the cached snapshot |
| `AndroidTapTests/tapPrintsWhatChanged` | Numbers in the result of an action |
| `AndroidTypeTests/multilineFieldOutlineValue` | Native field names and values |
| `AndroidTypeTests/pasteReturnsClipboardHint` | Hint for a clipboard error |
| `AndroidWaitTests/waitsForTheNewScreen` | Waiting for a screen after a tap |

## Open questions

A genuinely empty page can incur all three polls. These measurements
cover one WebView version. They cannot establish a maximum time for a
different page to expose its children.
