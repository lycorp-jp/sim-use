# 074 — Keyboard commands across platforms

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-28 |
| **Related** | [Shared options](../004-tap-optiongroup-consolidation/000-plan.md), [Linux](../008-linux-android-build/000-design.md) |

## Background

The three keyboard commands accept USB HID keyboard usages under `ios`.
Android shell input accepts Android key codes. Passing HID 4 (A) to
Android unchanged would press Back. The accessibility bridge supports
navigation keys only. It cannot inject general keyboard events.

## Goals

- Keep one numeric convention for `key`, `key-combo` and `key-sequence`.
- Preserve the simulator commands, batch steps and JSON output.
- Support Android on macOS and Linux without a new bridge.
- Keep physical iOS dispatch separate for a follow-up. Leave `batch` under `ios`.

## Design

Parse the keyboard arguments in SimUseCore. Validate the target limits
before any input. Route the top-level command through PlatformRouter.
Keep the simulator's HID event ordering and keyboard preparation.
Translate the whole request in AndroidBackend before calling Adb.
Reject an unmapped usage with its position. Use `input keyevent` for a tap
or a sequence. A positive delay separates calls. For an exact hold, pass
milliseconds to Android 15 or later. For a chord, use `input keycombination`
on Android 13 or later. Never substitute a sequence for a chord.

## Alternatives and decisions

| Decision | Alternative | Reason |
| --- | --- | --- |
| Check the SDK before chords | Detect the command by name | Android 12 and 12L pass zero modifier state. Android 13 accumulates it in argument order. |
| Reject unsupported durations | Use --longpress | The fixed system threshold can differ from the requested duration. |
| Check shell output | Trust exit status | Android 11 reported an unknown command with status zero. |
| Stop on uncertain input | Retry the action | The device can already have received part of the input. |

## Verification plan

Test routing, mappings, version gates, failure before injection and
partial delivery. Run the commands on Android 11 and 16 and check the
text field. Run selected key tests on an iOS Simulator. Run make build
and make test. No changes to the bridge, idb or the daemon protocol.

## Amendments

- 2026-12-28 — [Implementation and verification](001-action.md).
- 2026-12-28 — [Keys on a physical iOS device](002-physical-ios.md).
