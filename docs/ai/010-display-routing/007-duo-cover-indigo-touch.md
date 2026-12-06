# 010.007 — Duo touch input needs DTUHID on every display

## Context

Found on 2026-12-07 during the verification of #194. Environment: Xcode 27.2,
iPhone Duo on the device runtime `iOS-27-2-iPhone19-4` (24B91016s), Device Hub
closed. After a cold `simctl boot`, `dtuhidd` is absent, so the connection
selects Indigo. The routing resolver returns `.main` for the cover, so
`reachRoute` did not start `dtuhidd` (S6 handled only routed displays).

Each probe: cold boot, launch the Playground `tap-test` screen on the cover,
then `sim-use tap -x 200 -y 400 --device $UDID` and a read of `Tap Count`.

| Probe | Transport | Result |
| --- | --- | --- |
| 0.16.1, daemon, 3 taps | Indigo | 0 of 3, each `ok: true`; `dtuhidd` stays absent |
| 0.16.1, no daemon, 4 taps | Indigo | 0 of 4, each `ok: true` |
| Fold open and closed first, `SIM_USE_HID_TRANSPORT=indigo` | Indigo | 0 of 1 |
| Inner display active, `SIM_USE_HID_TRANSPORT=indigo`, `SIM_USE_DISPLAY_TOPOLOGY_CHECK=0` (no route) | Indigo | 0 of 2 |
| `ios button home` on the cold cover | Indigo | Arrives: SpringBoard becomes frontmost |
| Same state after `dtuhidd` started | DTUHID | 1 of 1 |

On this runtime, Indigo touch input reaches neither Duo display, while Indigo
button input arrives. The command reports success. The probe with no route on
the inner display shows that the touch does not go to the inner panel either.
[005](005-cover-screenshot.md) found a related default on the same Xcode: the
first class-0 framebuffer is the inner panel, not the cover.

## Change

Touch input on a multi-display simulator needs DTUHID on every display, the
cover included.

- `HIDInteractor.touchRequiresDTUHID(route:multiDisplay:)` is true for a
  route, as before, and for any display of a simulator whose topology has
  more than one integrated display.
- `reachRoute` uses it and starts `dtuhidd` for an auto-selected Indigo
  connection (`touchNeedsDTUHIDStart`), as S6 does for the inner display.
- The no-daemon refusal from
  [001.002](../001-daemon-and-hid-lifecycle/002-no-daemon-dtuhid-refusal.md)
  uses the same predicate, so a no-daemon cover tap on Indigo fails
  instead of being lost.

Keyboard and button input are not changed: Indigo button input arrives, and
the cached-connection rebuild from S6 (E51) already covers the keyboard once
`dtuhidd` runs. A forced `SIM_USE_HID_TRANSPORT=indigo` stays as set.

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Gate on `isMultiDisplay` | gate on the device type; gate on a cover route | The topology is already read for routing and is cached. A cover route would change the AX and capture paths, which work |
| Start `dtuhidd` before the first touch | refuse the touch | S6 already starts it on demand for the inner display; the same path works for the cover |

## Verification

Cold boot, Device Hub closed, same Duo:

| Probe | Result |
| --- | --- |
| Fixed build, daemon, 3 taps | 3 of 3; the first tap starts `dtuhidd` |
| Fixed build, no daemon, 3 taps | Each refused with "This display needs DTUHID…"; `dtuhidd` stays absent |
| Fixed build, tap `@5` text field on the cover, then `type "cover ok"` | The field reads `cover ok` |
| iPhone 18 Pro, iOS 27.2, cold boot: 2 daemon and 2 no-daemon taps | 4 of 4; `dtuhidd` stays absent |

- `swift test --filter HIDTransportReselectionTests`: 9 tests pass.
- `SIMULATOR_UDID=<duo> make e2e-ios-duo`: all 7 suites pass.

## Open questions

- Whether the iOS 27.1 Duo runtime has the same Indigo behavior. Only the
  27.2 device runtime is installed here, so a runtime regression is not
  ruled out.
- The E2E suites cannot cover this case: each Duo test folds first, which
  starts `dtuhidd`. A cold-boot case would need a reboot inside the suite.
