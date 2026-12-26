# 057/002 — Leave the device bridge out of the Android reset baseline

## Problem (2026-12-25)

On Android 16, `app-state --reset` listed the device bridge under PID 3848.
The next `ui --json` reported that this process had disappeared. `adb shell
pidof com.linecorp.simuse.devicebridge` still returned 3848.

`app-state` reports all running third-party apps, including the bridge. The
daemon's regular check excludes the bridge because sim-use can stop it during
setup. Using the full report as the reset baseline made an unchanged set of
processes look like an exit on the next command.

## Decision

Use the same exclusion for the reset baseline and the regular probe. Build
the report and the baseline from the same read. A second probe could see
a different set of processes and would cost another adb call. Keep the
bridge in the report and in explicit package queries.

## Verification

On an Android 16 emulator, compare `b01e11c` and this change with a fresh
daemon for each build. The bridge PID stayed at 2232 throughout. Both builds
reported `running` for `app-state --reset --bundle-id` with the bridge
package. Before the change, the next `ui` printed `PROCESS DISAPPEARED`.
After another reset, `ui --json` reported the same PID as gone. Neither
happened with the change. Both builds reported a real exit after an external
stop of Playground. A final reset cleared that event without adding another
bridge event on the next read in the new build.
