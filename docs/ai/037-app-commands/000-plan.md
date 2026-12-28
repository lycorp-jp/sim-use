# 037 — Launch, terminate and install an app

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-25 |

> Updated 2026-12-28: the refusal on physical devices was replaced by
> [CoreDevice app control](../073-device-app-control/000-plan.md).

## Background

An agent started an app with `simctl launch` or `adb`, waited, and then read
the screen with `ui`. When it stopped or installed an app this way, the next
sim-use command reported a crash. On main `49acf72` with an iPad mini on iOS
26.5, `simctl terminate` and `simctl install` both gave:

```text
================ PROCESS DISAPPEARED ================
com.cameroncooke.SimUsePlayground (pid 91207) was alive at the previous command and is GONE now.
Likely crash or termination, not a backgrounding. Verify before trusting subsequent actions.
```

The skill tells an agent to stop at this banner, so each intended restart
could end the work.

## Goals

- One command for each of the three tasks, the same on both platforms.
- `launch` returns the first screen with numbers that `tap` accepts.
- A stop that sim-use makes is no crash. All other disappearances still are.

## Decisions

| Question | Decision | Reason |
| --- | --- | --- |
| Names | `launch`, `terminate`, `install` | The names of simctl. `open` can also mean a URL, and `close` a dialog. |
| App that is running | Bring it to the front | The home screen does the same. `--restart` gives a new process. |
| Arguments for a running app | Refuse, and name `--restart` | simctl accepts them and drops them without a message. |
| Arguments on Android | Refuse | `am start` has typed extras, not process arguments. |
| App that is not running | `terminate` succeeds and says so | The wanted state is reached. |
| Uninstall, clear data | Not included | They destroy data, and iOS has no command that clears it. |
| Physical iOS devices | Refuse, and name the `devicectl` command | The other app commands do not reach them either. |

## Approach

`simctl` and `adb` do the work. idb has the same functions, but its
upgrade is in progress and nothing here needs it.

**Crash detection.** `ProcessLivenessTracker.accept` replaces the baseline of
one app with the processes that are there after the command. A reset of the
whole baseline would also hide the crash of another app.

**Screen.** `launch` uses the wait that follows each action, with one new
setting: it always gives the whole screen, also when there is no earlier read
or nothing changed. If the process of the launch is gone at the end of the wait,
the command fails. There is no extra time for this check, so a later crash is
found by the next command.

**Android.** The intent and flags are those of the home screen, so that a
running app comes to the front as it was. `am start` can print an error and
return 0, so the output is checked too. adb does not name the package that it
installed. Each installation gets a new directory, so the package whose path
changed is the one.

An activity can declare a process of its own, so the check after a launch looks
for the declared process. A service that still runs in another process does not
count. When `am start -W` stops waiting, the result is reported as unknown. An
app can have more than one icon (LeakCanary adds one); `launch` takes the first
activity, as Android does.
