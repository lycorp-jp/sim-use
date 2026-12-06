# 001.002 — Refuse short-lived DTUHID input

> Updated 2026-12-07. The loss needs another dtuhidd peer; the refusal stays transport-based. See [003](003-dtuhidd-concurrent-peer.md).

## Context

A standalone tap can report success before the app receives it. The host-side send barrier can complete before dtuhidd activates its virtual HID services. The [short-lived client investigation](001-dtuhidd-short-lived-clients.md) found no acknowledgement of digitizer consumption.

## Change

PR #194 requires the per-device daemon for events that use DTUHID. Check routed touch before starting dtuhidd because a secondary display or Resize Mode scene already requires that transport. Check each send attempt again because dead-transport recovery can rebuild an Indigo session on DTUHID. A refusal ends the command without replaying input or starting a daemon.

Main-display Indigo input and events that bypass the HID transport can still run in-process. In particular, `PostureController.send` sends device orientation over PurpleWorkspacePort.

`HIDInteractor.swift` records the transport using `dtuhiddPresenceHint` before upstream selects it in `FBSimulatorHID(...)`, so a nil hint or dtuhidd starting between the calls can still let input drop silently, a deliberate trade-off of allowing unknown transports.
