# 057 — Process reminders: Action log

## Decision (2026-12-25)

The daemon compares live processes **before** it runs the command. It can
know that A exited, but not whether a tap will land in B or return to Home.
Wait until the result is available before selecting **repeat** reminders.
Never filter a new event. Do not change the list in `ProcessLivenessTracker`
or the list returned to `--json` callers.

An app command supplies a target. A successful launch that reports a PID
already contradicts the old reminder. For `ui`, both result types supply
`appPackage`. For actions, `ActionSettle.publish` records the package of
the last observed screen in the current task. Commands without this
information cannot inherit an earlier command's foreground. The check
adds no screen reads and does not depend on writing the alias cache.

On iOS, use the existing definition of SpringBoard. On Android, the device
daemon resolves `android.intent.category.HOME` for the current user. Only a
text command with a pending reminder, no new event, no explicit target and
a known foreground needs the lookup. It costs one `adb` call on a cache
miss. The cache holds a result or a failure for 30 seconds, so a launcher
change or a failed lookup can affect reminders during that interval.

## Verification

Run Playground, open Settings, establish a live baseline, and stop
Playground outside sim-use. An explicit `sim-use terminate` normally updates
the tracker, so it does not exercise this path. Read Settings, tap there,
return home and launch Playground again. Check `process.pending` between
steps. Compare with `b01e11c` in separate daemons on the same device.

On iPhone 17 Pro (iOS 27.2) and the Android 16 emulator, both builds showed
the first report once. Two reads in Settings, a tap and a tap with
`--no-wait` repeated the warning four times before and zero times after
on each platform. Both the Home action and the next read on the launcher
kept the warning. The JSON reads in Settings and on Home kept the pending
app. After a launch with a new PID, the text did not repeat the old warning
and the next JSON read showed no pending app.

On Android the comparison started with a fresh daemon and `ui`. Of the
calls to adb through the CLI's adb executable, 25 became 26. Only the first
repeat read queried HOME. A separate run with `app-state --reset` also put
the live bridge in the pending list on both builds. That is a baseline
mismatch, not part of the text filter.

## Stable reads without aliases

A stable read can identify the foreground even when it cannot publish
alias numbers. On iOS 27.2, a batch that typed text and went Home withheld
the changed lines. A separate Home action had no earlier read to compare
with. In both cases a fresh read confirmed SpringBoard, but checking for a
publishable alias table had suppressed the reminder. Use the observation's
settle status instead. Both actions now show the reminder without exposing
the typed text or publishing aliases. A failed read or a timeout discards
any earlier foreground observation.
