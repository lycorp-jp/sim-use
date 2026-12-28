# 072.001 — Android screen state

## Outcome (as of 2026-12-28)

`ActionRouter.kt` checks `PowerManager.isInteractive` before it reads the
UI or sends input. It checks again after a blocking read. The lock action,
screenshots and device management do not depend on this check. This is not
an atomic guarantee: Android can go to sleep after the last check.

`BridgeClient` maps a refusal to `device_locked`. The optional daemon error
field `code` preserves the reason. A refusal is not a transport error. A
failed read after input does not retract the input or cause a retry.

The bridge also reports `KeyguardManager.isKeyguardLocked` on a tree or
before input. A tree that starts or ends on the lock screen cannot prove
absence. `AndroidWaitCommand` alone marks the wait snapshot incomplete.
It gives the lock screen as the reason on timeout, not the shared engine's
message about a web page.

`CommandKeyguard` belongs to a single command, not the connection. A fresh
screen read replaces the report from before input. Thus a swipe that
unlocks the device can finish on the app with no notice. Without a later
read, `keyguardAt: before_input` identifies the time of the observation.
The notice is independent of other advisories. The bridge protocol stays
at 2: old responses have no keyguard field and do not give these checks.
Install the matching APK with `android init`.

## Verification

On the emulator from the [investigation](000-investigation.md), repeat
`ui`, `tap @1`, `tap --point 300,900 --no-wait`, `type Hello` and `wait`
with the daemon and with `SIM_USE_NO_DAEMON=1`. During sleep these commands
failed with `device_locked`. Sleep during `wait --absent` also failed.
Five refusals left the last outline unchanged. After unlock, `tap @1`
increased the touch counter by one. Sleep after a swipe reported an unknown
result for scroll 1. `button lock` succeeded with a failed follow-up read.

The interactive swipe lock allowed positive matches and `wait --stable`.
`wait --absent` timed out. A tap with `--no-wait` recorded one send and no
tree reads with `SIM_USE_STATS=1`. A swipe returned to the app.

## Deviations from plan

The daemon previously omitted machine-readable error codes. Passing the
code through it was necessary for the two execution paths to agree.

## Open questions

The emulator entered sleep, not doze. This change was not tested on a
physical Android device. A keyguard can also be behind another activity.
