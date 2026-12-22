# 001.003 — Short-lived DTUHID input is lost when another peer is connected

## Context

The verification of #194 compared the 0.16.1 release with the PR build. With
no other `dtuhidd` peer, no-daemon taps on DTUHID reached the app. This does
not agree with the general claim in
[001](001-dtuhidd-short-lived-clients.md) that short-lived input on DTUHID is
lost. The probes below find the condition.

Environment: Xcode 27.2, iPhone Duo simulator on iOS 27.2, Device Hub closed,
`dtuhidd` started on demand by `sim-use ios fold` / `ios rotate`, Playground
`orientation-test` screen, sim-use 0.16.1 (`/opt/homebrew/bin/sim-use`).
Each probe is `SIM_USE_NO_DAEMON=1 sim-use tap --id corner-… --device $UDID`,
then a read of `corner-last-tapped` with `sim-use ui --json --no-raw`.

| State before the no-daemon taps | Display | Delivered |
| --- | --- | --- |
| `dtuhidd` running, no sim-use daemon (`daemon stop --all`) | inner | 4 of 4 |
| `dtuhidd` running, no sim-use daemon | cover | 4 of 4 |
| A sim-use daemon sent one tap first, so it holds a DTUHID peer | inner | 0 of 4 |

All taps reported `ok: true`. Commands that do not use the HID transport
(`fold`, `rotate`) did not change the result. Only a daemon that had sent HID
input made the no-daemon taps fail.

The `dtuhidd` log
(`xcrun simctl spawn $UDID log show --predicate 'process == "dtuhidd"' --style compact`)
shows the cause. The time is measured from `Received peer event` to
`Activated admin HIDEventSystemClient`, which comes before the creation of
the per-peer virtual HID services:

| Other peer connected | Samples | Setup time | Client exit after `activating connection` |
| --- | --- | --- | --- |
| No | 7 | 1–2 ms | ~105 ms later (after the events were read) |
| Yes | 5 | 232–235 ms | 0–1 ms (the client had already exited) |

A no-daemon command keeps its connection for about 105 ms: the 80 ms drain in
`FBSimulatorDTUHIDTransport.flush()` and the 25 ms stabilization delay. That
is enough when the setup takes 1–2 ms, and not enough when it takes ~230 ms.

## Change

The refusal from [002](002-no-daemon-dtuhid-refusal.md) stays as it is: it
refuses all no-daemon input on DTUHID, also when no other peer is connected.

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Refuse by transport, not by peer state | (a) refuse only when another peer is connected; (b) hold the connection longer; (c) refuse by transport | (a) The CLI cannot see all peers: Device Hub and other CoreDevice clients are possible peers, and a peer can connect after the check. (b) is a timing guess: [001](001-dtuhidd-short-lived-clients.md) lost 2 of 3 taps with `--post-delay 1`. (c) gives the same result in every state |
| Make `FBSimulatorHIDEvent.usesHIDTransport` an exhaustive switch | keep `default: return false` | A new upstream case must be classified. A wrong `false` lets input drop silently |
| Add an E2E case with `SIM_USE_HID_TRANSPORT=dtuhid` and `SIM_USE_NO_DAEMON=1` | rely on the hub matrix legs | The forced transport gives the same state on every leg. The refusal comes before `dtuhidd` starts, so the Hub-closed legs keep their `dtuhidd` gate. Measured: `dtuhidd` absent before and after the probe |

Files: `Sources/iOSSimBackend/HID/HIDInteractor.swift`,
`Tests/HIDTransportReselectionTests.swift` (all 13 event shapes),
`Tests/TapTests.swift` (`noDaemonDTUHIDTapRefused`), and a comment in
`scripts/e2e-matrix.sh` `probe_transport`, which now exits non-zero on hub legs.

## Open questions

- Device Hub is probably a permanent peer. That would explain the 0 of 3
  result on the hub leg in [001](001-dtuhidd-short-lived-clients.md). Not
  verified: these probes ran with Device Hub closed.
- A ~230 ms setup does not explain the loss with `--post-delay 1` in
  [001](001-dtuhidd-short-lived-clients.md). That question stays open.
