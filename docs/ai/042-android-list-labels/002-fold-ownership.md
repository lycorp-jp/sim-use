# 042.002 — Keep Android label folding inside the source subtree

## Context

In Chrome on Android 15, an empty clickable View covered the screen.
The page description and the list of suggestions were in two other
branches. The View had no children. The renderer used depth and bounds
to select the page description for the View. It then discarded the
suggestion text inside the same rectangle.

The first row kept its own folded label. Each other row had a label
and a separate action at the same depth. These rows did not fold, so
only the action icons kept their labels. Both text and JSON lost the
suggestion text before the text-only compaction step.

## Change

Record the original subtree ranges for both output modes. A wrapper can
adopt a label only from its own subtree. Only descendants of that label
can be removed as decoration. Keep the bounds and interaction checks.
A suggestion and its refinement action must remain separately selectable.

## Verification

Render each saved bridge tree with the old and new renderers. Compare
the compact and expanded text, the entries and the list summaries.
Count compact text lines including blank lines. Count tokens with
`o200k_base` and one trailing newline.

| Screen | Lines | Tokens | Entries |
| --- | ---: | ---: | ---: |
| Chrome suggestions | 23 → 34 | 462 → 820 | 16 → 27 |
| Settings | 18 | 376 | 38 |
| New contact | 24 | 404 | 17 |
| Icons | 27 | 503 | 24 |
| Sheet | 4 | 46 | 1 |
| Dialog | 4 | 47 | 1 |
| WebView | 30 | 586 | 25 |
| Playground menu | 12 | 230 | 7 |
| Playground scroll-test | 25 | 556 | 16 |
| Playground tap-test | 10 | 183 | 5 |
| Playground text-input | 11 | 196 | 6 |
| Playground swipe-test | 9 | 154 | 4 |

Only Chrome changed. Rows 2 through 6 each regain a description and a
TextView. The overlay and page description now have separate entries.
All five exact text selectors resolve to the TextViews. The five actions
still resolve to their own icons. The list numbers stay the same, but
the additional entries change some `@N` numbers.

Run `swift test --filter AndroidOutlineRendererTests` to check the
overlapping branches and the cleanup of a folded label in both modes.
