# 010.008 — Check the display list before the Resize Mode session

## Context

The `Resizable` display is not always present (#190). The session query
itself can create it. On Xcode 27.2 with Device Hub closed, start an iPhone
17 Pro simulator and run the following commands before any sim-use command:

```sh
xcrun devicectl device info displays --device "$U"
xcrun simctl io "$U" enumerate
xcrun devicectl device info appResize --device "$U" --json-output - --timeout 5 --quiet
xcrun simctl io "$U" enumerate
```

On iOS 27.0 and 27.2, the first query left only the LCD. The session query
returned CoreDevice error 24004 (no session) but allocated a 7680 x 4320
framebuffer (132,710,400 bytes). On `b3dc4c1`, the first `sim-use ui` did
the same on two boots per runtime. With `SIM_USE_RESIZE_SESSION_CHECK=0`
set before daemon startup, two reads per runtime left only the LCD.

## Change

Skip `info appResize` only when the list is complete, is not empty, and
contains only integrated panels. In that case, clear the cached session.
Do not infer an active session from a virtual display:
the display can remain after the session ends. If the list is unavailable
or incomplete, keep the session check. Otherwise a touch could go to the
main display while the app is on another display.

A single integrated display does not imply a fixed display list. A change
in the accessibility root size can signal a new session.
Refresh a panel-only list on that change. Once a virtual display exists,
use the session monitor to detect scene changes. Without a root signal,
the single-panel list expires after 5 seconds, the former interval between
session queries. With multiple panels, keep the 2-second limit and refresh
on root changes. Keep the separate check for a session whose display ID
changed on reboot.

## Verification

On each runtime, compare two release builds after separate reboots of the
same simulator. Start a fresh daemon. Run `sim-use ui` four times, wait
5.2 seconds, then run it twice more. Check `xcrun simctl io "$U" enumerate`
before the first read, after it and after the last read.

| Per runtime, six reads | `info displays` | `info appResize` | 8K buffers after first / last read |
| --- | ---: | ---: | ---: |
| Before | 1 | 2 | 1 / 1 |
| After | 2 | 0 | 0 / 0 |

On both runtimes, start a 560 x 874 session after an ordinary read, then
end it. Repeat with the session active before daemon startup. Within each
sequence the daemon PID stayed the same. The outline and screenshot size
followed the app between 560 x 874 and 402 x 874. The Playground reported
(450, 650) during the session and (110, 300) after it ended.
