# 001 — Route keyboard commands by target

2026-12-28

## Change

The three top-level verbs parse USB HID usages in SimUseCore. The simulator
and its batch parser build the same HID events. The explicit `ios` commands
remain available. The physical iOS branch rejects the request before input.

Android translates the entire list before sending any key. HID 4 becomes
Android 29 (A). HID 74 becomes 122 (Move Home). Command maps to Meta.
A zero-delay sequence goes in one request. With a delay, each confirmed
call advances the count and HostWait records the pause. If a call fails or
the sequence is interrupted, stop and report the confirmed prefix.

The version checks follow the Android input shell implementation.
[Android 12L](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-12.1.0_r1/services/core/java/com/android/server/input/InputShellCommand.java#L467-L515)
sends a zero modifier state.
[Android 13](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-13.0.0_r1/services/core/java/com/android/server/input/InputShellCommand.java#L534-L569)
accumulates modifiers in order.
[Android 15](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-15.0.0_r1/services/core/java/com/android/server/input/InputShellCommand.java#L400-L469)
accepts a duration in milliseconds.

## Verification

The routing and JSON tests failed before implementation. The first full run
found a stale top-level redirect assertion and an uncounted delay. The
redirect assertion now covers batch and the delay uses HostWait.

- `make build` and `make test` passed on macOS after both fixes.
- Android 11 and 16 emulators passed both AndroidKeyTests cases each.
  Typing A, B, C and Backspace produced `ab`. A later unmapped usage
  caused no change. Ctrl+A followed by C replaced the selection on Android
  16. Android 11 refused Ctrl+A and left `ab` unchanged.
- A separate native field recorded Android code 29 for HID 4. On Android
  16 the selection changed from 2..2 to 0..2, Shift+D replaced the
  selection with D and a timed E produced De. On Android 11 the CLI
  refused the timed press. The checks did not measure hold precision.
- On iOS Simulator 27.2, the three KeyTests cases, KeyComboTests/cmdA
  and KeySequenceTests/keySequenceWithDelay passed. The Playground
  detected A then b. A separate `ios batch` combining a key, a sequence
  and a Shift chord produced c, d, e, F in that order.

No physical device, Linux host or paid agent evaluation was used.

## Library compatibility

The simulator commands retain their public argument properties and static
`validateOptions` methods. Moving the properties into a package-only option
group broke Swift callers even though the CLI still worked. Both command
forms build the same validated action in SimUseCore, and the simulator
applies its limits before building HID events.

A client with a different Swift package name failed to type-check against
the first implementation with all six properties and three methods missing.
The same client type-checked after the fix. SimulatorKeyboardAPITests
uses a regular import to exercise parsing, mutation and validation.
The three legacy commands also passed a timed key, a single modifier and
a key sequence on iOS Simulator 27.2 after the fix. The sequence produced
hello and the mixed batch still produced c, d, e, F.
