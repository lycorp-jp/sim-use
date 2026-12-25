# 042 — Compact list rows in Android UI text

[AndroidOutlineRenderer](../../../Sources/AndroidBackend/Normalizer/AndroidOutlineRenderer.swift)
records the original range of each subtree before sorting. After alias
assignment, it checks that a clickable list row owns every item the
outline would indent below it. Static labels must survive escaping and
truncation unchanged. A hidden wrapper with its own action, an input,
a switch, a label with a separate value or an ambiguous group prevents
the entire fold. The existing single-label fold is unchanged.

Both Android UI entry points opt in only for text. The `includeRaw`
flag alone cannot distinguish the text command from `--json --no-raw`.
All entries stay in the same order for the cache and action verifier.

The [output budget tests](../../../Tests/AndroidBackendTests/AndroidTextOutputBudgetTests.swift)
keep the existing chat example and add a two-row list. Its original
294 bytes exceeded the new 169-byte limit before the change.

## Six screens on Android 16

Counts use o200k_base with process warnings removed and a single trailing
newline. On each screen, both text entry points agreed. JSON entries,
lists and the expanded outline matched before and after, with and
without `--no-raw`.

| Screen | Before | After |
| --- | --- | --- |
| Settings | 970 | 376 |
| New contact | 404 | 404 |
| Icons | 503 | 503 |
| Sheet | 46 | 46 |
| Dialog | 47 | 47 |
| WebView | 586 | 586 |
| Total | 2556 | 1962 |

The total fell by 23.2%. Only Settings changed.

## Checking the targets

On an Android 16 emulator, each run started at the top of Settings
with a fresh text read. The row and both ways of addressing the title
opened the Apps page. A separate read found `Recently opened apps` and
`See all 27 apps` each time. Android reported the Settings subpage
as the resumed activity.

| Selector | Target | Tap point in pixels |
| --- | --- | --- |
| `tap @15` | Row | (540, 1189) |
| `tap --label Apps` | Title | (271, 1163) |
| `tap @16` | Title omitted from text | (271, 1163) |

The JSON comparison ignored the per-read snapshot ID. The only raw
tree difference was the available space in an offscreen storage row.
The other five raw trees matched.

The icon, dialog, sheet and WebView scenes found 48 of 48 expected
elements. All 42 taps hit their intended targets. The WebView retained
the two known unnamed fields and the existing Unicode paste limitation.
