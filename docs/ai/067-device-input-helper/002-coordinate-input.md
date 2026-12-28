# 067 — Input at a point

| | |
| --- | --- |
| **Date** | 2026-12-26 |
| **Follows** | [000-plan.md](000-plan.md) |

The first commands that use the helper: `tap` and `long-press` at a point,
`swipe`, and `button home`. An element on a physical device still goes over the
accessibility channel (007).

## Command

`sim-use-device-input <version> send <request>` sends one input. The request
is a `DeviceInputRequest` as JSON: the UDID and a tap, a swipe or Home. The
module `DeviceInputProtocol` has the request, the reply and the rules below, so
both programs use the same types and unit tests need no device.

`touch --down --up` is a tap with `--delay` as its hold (added 2026-12-28).
`--down` or `--up` alone is refused with the text that Android gives, because
the helper sends an input as a whole. That text never came to the terminal
before: a `ValidationError` that is thrown after the parser loses its message,
so it is a `CLIError` now.

`IOSDeviceInput` starts the helper that is beside sim-use, with the shared
version. A success needs a complete confirmation: exit code 0, `ok`, the same
version and the version of iOS. When the helper ends without it and without a
failure, the result is `outcome_unknown`: it is possible that the input was sent.

## Coordinates

Points of the screen in its present orientation, origin at the top left. That is
a pixel of `sim-use screenshot`, divided by the scale. A later `ui` with frames
must use the same points.

## Checks before an input

The helper reads the lock state, the details and the displays of the device
with `devicectl`, at the same time. idb needs two of the three answers, so the
patch gives them to sim-use through a `review` closure in place of a second
read. A refusal sends nothing. Each has its own `code`:

| `code` | Reason for the check |
| --- | --- |
| `device_locked` | CoreDevice accepts input for a locked device and reports success. |
| `device_not_wired` | CoreDevice changes to Wi-Fi without a message. When the cable was removed, 2 of 24 taps got lost and all were reported as sent. |
| `stale_orientation` | An iPad can report an old orientation of its display after a turn. idb then sends the touch to another point. See [005-stale-orientation.md](005-stale-orientation.md). |
| `point_off_screen` | A pixel position is the usual mistake. The hint has the scale. |

- After an input, the helper reads the connection again. If it changed, the
  result is `outcome_unknown`.
- The helper stays for 0.5 s after an input. CoreDevice drops an input that is
  still on its way when the process ends.
- The device needs 0.14 s to 0.22 s to open its input channel after CoreDevice
  reports that it is ready. It collects the events that come before that and
  handles them together: a swipe of 0.3 s took 0.13 s, and a press of 0.8 s took
  0.62 s. There is no signal for the end of this time, so the patch waits 0.4 s
  before the first event.
- idb started each pause when the event before it was sent, so the delays added
  up: a swipe of 0.6 s took 0.90 s. The patch counts from the planned time. Its
  timers also had the tolerance of a dispatch queue, which made 5.2 s of a press
  of 4.9 s. The patch uses a timer without tolerance.
- The patch raises the time limit of idb for one operation from 10 s to 12 s.
  With the wait of 0.4 s, an input of almost 5 s did not fit any more.
- Only iOS 26 and 27 were measured. On other versions the command works and
  gives the advisory `unverified_os_version`.

## Time

Median of 12 taps on an iPad Pro 11 (iPadOS 26.7.4, cable, debug build):

| Part | Seconds |
| --- | --- |
| Start sim-use and the helper, load CoreDevice | 0.12 |
| Read and check the state of the device | 0.29 |
| Connect (0.4 s of it is the wait), and send the touch (0.05 s long) | 0.86 |
| Wait for the delivery, and check the connection | 0.53 |
| **Total** | **1.81** |

Each command connects again, so taps in sequence have the same time. A
connection that stays open is the correction. It belongs to the daemon and is
not part of this change.

## Limit: the input service of the device gets slower with each connection

> Corrected in [003-resident-helper.md](003-resident-helper.md): the number of
> helper *processes* counts. A helper that stays removes the limit in normal use.

`dtuhidd` on the device does not recover fully when a client goes away. This is
the result of one tap for each connection, on a service that was just started:

| Connections | Moves that arrive from a swipe of 1.0 s (34 sent) | Largest gap | Taps of 0.05 s |
| --- | --- | --- | --- |
| 0 to 130 | 33 to 34 | 52 to 62 ms | all arrive |
| about 200 | 31 to 32 | 91 to 93 ms | all arrive |
| about 260 | 26 | 145 to 202 ms | all arrive |
| about 390 | 19 | 167 ms | all arrive |
| about 455 | 16 | 166 ms | **0 of 5 arrive** |

- From about 250 connections, some commands end with `outcome_unknown`. The taps
  that get lost at the end are **reported as sent**.
- A test program without the wait of 0.4 s lost 3 of 30 taps at 210 connections,
  and all taps from 240.
- The number of inputs does not count: 12 processes that each sent 40 taps, with
  a separate call for each tap, changed nothing. The service seems to get slower
  with each process that uses it. The connections were not counted.
- It is not the end of the helper: a helper that closes its connection and stays
  for 1.5 s more gives the same result.
- A restart of the service repairs it at once. The service starts again with the
  next input:

  ```bash
  xcrun devicectl device info processes --device $UDID | grep dtuhidd
  xcrun devicectl device process signal --signal SIGKILL --pid <pid> --device $UDID
  ```

It is not an effect of sim-use. The first series, with all taps lost from 240
connections, used a small program with the input module of idb at `fae388f`,
without the changes of this patch except for the coordinates of an iPad.

sim-use does not restart the service, because another client, such as Device
Hub, can use it at that time. It counts its own inputs for each process of
`dtuhidd` in `~/.sim-use/<udid>/input-service.json`, and from 150 each command
gives the advisory `input_service_worn` with the restart command. The helper
reads the process list while it waits for the delivery. That takes 0.33 s of the
0.5 s, so a tap is not slower (median of 12: 1.83 s). Inputs of other programs
are not counted. The device test script restarts the service before a run. A
connection that stays open, as in the section above, should also keep normal use
below this limit. That is not measured yet.

## Tests

`make e2e-device` builds, signs and installs the Playground, restarts
`dtuhidd`, runs `IOSDeviceInputE2ETests`, removes the Playground and restores
the orientation.
The Playground scene `baseline-touch-record` records the touches that UIKit
receives. The tests compare these with the points that were sent, and never
trust sim-use for the result. They cover the four orientations of an iPad, the
hold time, a swipe, Home, a point from a screenshot, and fast turns, where a
tap must arrive at its point or be refused.

`make e2e-device ARGS=--manual` adds the cases that need a person: lock, a turn
by hand, and a cable that is removed.

The Playground gets a bundle identifier of its own on the device, because the
script removes it.
