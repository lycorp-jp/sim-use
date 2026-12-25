# 056 — A single status line on iOS Simulator

| | |
| --- | --- |
| **Status** | [Implemented](001-action.md) |
| **Anchor date** | 2026-12-26 |
| **Related** | [Display routing](../010-display-routing/000-plan.md), [Numbered targets](../017-alias-verification/000-plan.md) |

## Problem

The time, an empty Dynamic Island, cellular signal, Wi-Fi and battery
use five lines on a typical iPhone. The status bar can scroll a list
to the top. The return button can also navigate to a different app.

## Decisions

- In full-screen text reads, summarize passive status items after assigning
  aliases. Use the original number and frame of a right-hand icon. Never
  target the center of the combined frames, which can be the Dynamic Island.
- Use accessibility traits and geometry. A sidebar can contain the clock
  and unrelated buttons. Keep controls separate and leave uncertain layouts
  alone. Omit only a confirmed empty island from the summary.
- Keep the original entries, alias cache, selectors, point reads, JSON
  outline and action feedback. Do not request any additional device reads.

## Verification

Check both command forms, region membership, device variants, text size
and selectors. Compare seven pages and count reads. Verify the scroll
position and the foreground app after tapping.
