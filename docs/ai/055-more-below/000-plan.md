# 055 — More content below the screen

| | |
| --- | --- |
| **Status** | Android implemented, in review; iOS open |
| **Anchor date** | 2026-12-26 |

## Background

`ui` lists what is on the screen. Nothing said that a list goes on, so an agent
had to guess whether to scroll. Another tool prints this and we did not.

## What the systems say

Android, API 36 emulator, read at the top, in the middle and at the end:

| Screen | Scroll actions | Correct? |
| --- | --- | --- |
| Settings home, outer `ScrollView` | `down` until the end | yes |
| Settings home, the list inside it, same bounds | always `backward` | no |
| Settings, all apps (Compose) | `down` until the end; `up` at the top too | `down` yes, `up` no |
| Contacts, playground list | only `forward` and `backward` | yes, but without a direction |
| Page in Chrome | `down` 3 s after the end too; a node refresh does not help | no |

Chrome has other evidence in the same tree. Text below the screen is invisible,
has no height, and is at the lower edge of the page. It is there at the top and
in the middle, and gone at the end.

iOS: the page count of a scroll bar is only in the slow deep read, and the rows
that [031](../031-cut-off-elements/000-plan.md) finds are on some screens only.
This needs its own plan after the idb update.

## Design

- The bridge sends `scrollActions` for a scrollable node. The key is optional, so
  the protocol version stays: an older client ignores it, and without it a
  native list gives no hint.
- `down` on a visible container means more below. `forward` alone counts for a
  `ScrollView` or `ListView`, or when the children are in one column.
- In a `WebView` only the text below the edge counts. An app can wrap the page in a
  second `WebView` that does not scroll; the check looks inside it.
- Text fields and number pickers do not count: they scroll their own value.
- The last line of the outline is ``More below: `sim-use scroll down`.`` When
  `scroll` could not choose between areas, the line adds `--in`.
- `--json` has `moreBelow: true`, or no key.
- No extra read of the screen.

## Decisions

- **Only below.** `up` is not reliable, and an agent usually knows that it
  scrolled down.
- **No sign, no hint.** A missing line is not proof of the end. A wrong line
  costs a scroll for nothing, and then the agent stops trusting it.
- **Last line, not the header.** An agent that reads to the end of a list needs
  it there. A note in the header would be 24 bytes shorter, but far from the list.
