# 042 — Show static Android list labels on their row

| | |
| --- | --- |
| **Status** | Implemented, see [results](001-action.md) |
| **Anchor date** | 2026-12-25 |
| **Related** | [Numbered targets](../017-alias-verification/000-plan.md), [WebView](../027-android-webview/000-investigation.md) |

## Background

A single Settings destination can take four lines in the Android outline.
The row handles the tap. Its title, icon and summary have no actions of
their own. The existing single-label fold changes the entry that owns a
label. Doing that for multiple labels would break exact label lookup.

## Design

Only the two Android text UI entry points request compact list rows.
Show each label in separate quotes on the unnamed clickable parent.
Use the parent's number, list alias, role, identifiers and frame.
Leave the original entries in place, including the numbers omitted
from the text. JSON, including the outline with raw data omitted, stays
expanded. Keep WebViews, actionable children and ambiguous groups expanded.

## Verification

Compare six screens before and after, exercise the compact Settings row
by number, child label and child number, and run the icon, dialog, sheet
and WebView scenes. Check the text budget alongside the structured entries.

## Amendments

- Updated 2026-12-28: Restrict label folding to the source subtree — see [002-fold-ownership.md](002-fold-ownership.md).
