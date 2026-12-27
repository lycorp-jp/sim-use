# 067 — Helper that stays

| | |
| --- | --- |
| **Date** | 2026-12-27 |
| **Follows** | [002-coordinate-input.md](002-coordinate-input.md) |

## Problem

With a helper for each input, the input service of the device (`dtuhidd`) gets
slower, and after about 450 inputs it loses short taps while each command
reports success (002). 002 says that the number of connections counts. That was
an assumption: nobody counted connections. What was measured is the number of
**processes**. In the series "480 taps over 12 connections", 12 processes each
made 40 separate calls of `touch()`, and idb opens its channel again for each.

## Trial

One process of the helper, iPad Pro 11, cable, without a change of the idb patch.
The touches are those that the Playground recorded:

| Step | Result |
| --- | --- |
| New service: 5 taps, 5 swipes of 1.0 s | 5 arrive; 34 moves each, largest gap 32 to 36 ms |
| 500 taps | 500 arrive at their point, no error, median 1.64 s, slowest 3.33 s |
| 5 swipes after that | 34 moves each, largest gap 31 to 34 ms |
| 10 minutes without an input, then 5 taps | 5 arrive |
| `dtuhidd` killed, then 5 taps of the same process | **0 arrive, all 5 are reported as sent.** `dtuhidd` does not start again. |

One process is thus sufficient. But a process that used a `dtuhidd` which is
gone must not send any more. A new process starts the service again.

## Design

`sim-use-device-input <version> serve <udid> <identity>` runs a `DaemonServer`
of SimUseCore for one device. sim-use reaches it with `DaemonClient`, which got
a parameter for the program to start. The rules of the simulator daemon apply
as they are: start on demand, one request at a time, end after 10 minutes, no
second delivery of a command, and recovery after a crash. `sim-use daemon stop`
and `daemon status` need no change.

Without `--device`, sim-use takes the only live daemon. The files of the helper
are in the same directory, so `DeviceResolver` skips the UDIDs of physical
devices. Without that, `ui` or `tap` went to the device for 10 minutes after an
input, and not to the booted simulator.

The identity has the path, the inode and the date of the helper file. A new
build with the same version thus replaces the running process.

`ResidentInput` has the rules for the process:

| When | What | Result |
| --- | --- | --- |
| Before an input | `dtuhidd` has another process ID or does not run, or the tunnel to the device has another address (cable, restart of the device) | `helper_outdated`: nothing was sent. sim-use stops the process and sends the input with a new one. |
| After an input | `dtuhidd` has another process ID, does not run, or cannot be read | `outcome_unknown`, also for the first input of a process. The process is stopped, and the input is not sent again. |
| The device refuses (locked, no cable, orientation, point) | | The process stays. |
| No input was sent yet | The first input fails | The process is stopped. |

When no process can stay, sim-use uses the helper for one input, as before.
`SIM_USE_NO_DAEMON=1` always does that. The advisory `input_service_worn` now
counts helper processes. Its limit is still 150.

## Decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| The helper stays | The per-device daemon of sim-use | sim-use must not link CoreDevice, so its daemon would need the helper too. The other commands for physical devices do not use the daemon yet (#120). |
| Use `DaemonServer` | A small server of its own | The rules for delivery and recovery exist and have tests. The cost is the size: 7.5 MB to 9.9 MB for the helper without local symbols, 2.8 MB to 3.8 MB compressed. |
| A new process for a new `dtuhidd` | Connect again in the same process | In the trial, each new `touch()` of the old process opened a new channel, and all were lost. |

## Where the time of a tap goes

Not a new measurement. The parts are from 002 (iPad Pro 11, median of 12, helper
for each input), and the trial above agrees with their sum:

| Part | Seconds | Where | In a helper that stays |
| --- | --- | --- | --- |
| Start sim-use and the helper, load CoreDevice | 0.12 | sim-use | The start of the helper is gone |
| Read and check the state of the device | 0.29 | idb starts `devicectl` for the details and the display; the helper reads the lock state at the same time | Same |
| Open the channel | about 0.41 | idb: usage assertion, display observation, HID capability, and their release | Same: idb does it for each input |
| Wait until the device is ready | 0.40 | A fixed wait in our patch of idb | Same |
| The touch | 0.05 | idb | Same |
| Wait for the delivery, and check the connection | 0.53 | Helper: 0.5 s fixed | Same |
| **Total** | **1.80** | | **1.68** from the parts, 1.64 in the trial |

"Open the channel" is the rest of 0.86 s after the wait and the touch. It was
not measured alone. To be much faster, idb must keep its channel between inputs
(0.41 s and 0.40 s). This change does not do that.

### Measured on a device

The sum above is an estimate, and a real tap does not show the gain. One tap of
each build in turn, 15 rounds, iPad Pro 11 (iPadOS 26.7.4), old `cd8a899`, new
`4a28737`:

| Build | Median | Middle half | Slowest |
| --- | --- | --- | --- |
| Before this change | 1.85 s | 1.80 to 1.90 s | 1.94 s |
| The helper stays | 1.85 s | 1.84 to 1.89 s | 1.91 s |
| `SIM_USE_NO_DAEMON=1` | 1.86 s | 1.84 to 1.90 s | 1.96 s |

By round, the helper that stays took 0.03 s more than the old build (median),
and more in 10 of 15 rounds. The Mac was also busy with other work. **The change
does not make a tap faster, and the cost, if there is one, is a few hundredths
of a second.** Its purpose is that taps are not lost.

## Tests

- `ResidentInputTests`: the rules, without a device.
- `ResidentHelperTests`: sim-use against a program that behaves like the helper.
  It crashes, hangs, is outdated, or cannot start.
- `IOSDeviceInputE2ETests`: many inputs of one process, a restart of `dtuhidd`,
  and a crash of the helper. `scripts/test-runner-device.sh --taps 500` is the
  long run. It also prints the time of a tap with and without the resident helper.
- `--manual`: a tap arrives after a lock, and after the cable was removed.
- `--restart`: a tap arrives after a restart of an iPad. It is an option of its
  own, because it restarts the device. An iPhone is refused, and a person must
  type `restart` in a terminal right before the test.

Results on devices, all with `4a28737` (the iPhone suite with `c07b24a`), one
run each. The last three rows compare the point, the press and the release of
the next tap with those that the Playground recorded:

| Test | iPad Pro 11 (iPadOS 26.7.4) | iPhone 15 Pro Max (iOS 27.2.1) |
| --- | --- | --- |
| Automatic suite | 12 pass | 12 pass |
| `--taps 500` | pass, 1052 s | not run |
| Lock, then unlock | not run | pass |
| Remove the cable, then connect it | not run | pass |
| Restart of the device | pass | refused by design |
