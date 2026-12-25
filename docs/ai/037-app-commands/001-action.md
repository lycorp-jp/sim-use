# 037 — Launch, terminate and install an app: Action log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-25 | Added the three commands, at the top level and under `ios` and `android`. | [Plan](000-plan.md) |

## Verification

Run with the daemon on an iPhone 17 Pro simulator (iOS 26.5) and an Android
emulator (API 36), with the Playground of each platform:

| Case | Result on both |
| --- | --- |
| `terminate`, then `ui` | No crash banner |
| `install` while the app runs, then `ui` | No crash banner, and the output says that the app was stopped |
| `launch` of a stopped app | First screen with numbers |
| `launch` of a running app | Same pid |
| `launch --restart` | New pid |
| App that throws 0.3 s after its start | `launch` fails, and the app is not started again |
| Process killed after a `launch`, then `ui` | Crash banner, as before |
| Id with a missing letter | Error with the correct id as a suggestion |

Settings on Android stayed on its Apps page when it came back to the front.
The Android Playground shows its menu again, because it draws itself from each
new intent.

On the simulator, Maps was still changing after the 3 s limit. The output says
so and gives no numbers, as for any action.

## Limits

- An `.ipa` or `.aab` is not accepted.
- With `--no-wait`, `launch` does not check that the process stays.
