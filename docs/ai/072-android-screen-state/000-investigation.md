# 072 — Android screen state

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-28 |
| **Related** | [Bridge recovery](../012-android-bridge-discovery/000-plan.md), [Text focus](../015-android-type-focus-wait/000-investigation.md) |

## Reproduction

On an Android 16 emulator (API 36, Google APIs, arm64, 1080 × 2400),
open an activity with one full-screen button that counts touch-down events.
Read the screen and tap at `300,900` before sleep, after
`adb shell input keyevent KEYCODE_SLEEP`, after wake with the swipe lock
still showing, and after unlocking. Run `android init` with each build first.

| Build | Events before the first tap | Awake | Asleep | Swipe lock | Unlocked |
| --- | ---: | ---: | ---: | ---: | ---: |
| 0.16.1 | 3 | 4 | 4 | 4 | 5 |
| 8ec53b2 | 5 | 6 | 6 | 6 | 7 |

All taps returned success. The app did not receive the tap during sleep.
Both builds listed ten System UI controls during sleep. The tree does not
have to be empty. On `8ec53b2`, `wait --absent` also returned success when
the device went to sleep while the command waited for the button to go away.

## Decisions

- Check `PowerManager.isInteractive` in the bridge. It is false during sleep
  and doze, even with no lock configured. Do not infer this from the app
  name or an empty tree. No extra adb command or cached state is necessary.
- Refuse a read or input with `device_locked` before the action. Check the
  state again after a blocking read. Do not turn a failed observation after
  dispatch into a claim that no input was sent. Do not retry an action.
- Keep the lock action and diagnostic captures available. A lock command
  can itself cause the next read to fail.
- Distinguish an interactive lock screen from sleep. On a swipe lock,
  `KeyguardManager.isDeviceLocked()` was false, `isKeyguardLocked()` was true.
  A swipe from `540,1900` to `540,400` in 0.3 s returned to the activity in
  three of three trials. Refusing all input would prevent this use.
- Report the keyguard state with the operation that saw it. The keyguard
  can be behind another activity. It does not prove that a PIN is required.
  A lock screen cannot prove that a control in the app has gone away.

## Verification plan

Test the bridge routes, structured errors and both command entry points.
Repeat the sleep, wake and swipe sequence. Check that the first action after
wake works without a new session and that refusal does not replace aliases.
