# 057 — Show process reminders only where they apply

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-25 |
| **Related** | [Action results](../019-action-settle/000-design.md), [App commands](../037-app-commands/000-plan.md) |

## Problem

After app A exits, the next command reports the disappearance. Later
commands in app B keep warning that the caller may be on the home screen.
The daemon has evidence that A is gone, not that the caller is looking at A.
The warning can contradict the app header on the very next line.

## Decision

Keep the first report even when B is already in front. For subsequent
text output, show only the reminder for an explicit target. Otherwise use
the foreground package from this command's read or its last observation
after an action. On the home screen, show all outstanding reminders. If the
command has neither a target nor a current read, show none. A past alias
table is not evidence of the current foreground.

Do not remove pending events from the tracker. They still matter when the
caller returns home. Keep the full list for `--json`, and keep the existing
rules for a relaunch, an idle interval and `app-state --reset`.

Use SpringBoard on iOS. On Android, resolve the default HOME activity only
when a pending reminder needs a foreground decision. Cache the result for
a short interval in the device daemon. Hard-coded launcher names would miss
third-party home apps. The trade-off is a short delay before a change of
launcher takes effect. Do not add a screen read on either platform.

## Checks

Exercise both platforms with a real exit outside sim-use. Compare the first
report, later reads and actions in Settings, Home, and recovery after a
relaunch. Check that JSON still includes the full pending list. Test two
pending apps, missing foreground information and HOME query counts separately.
