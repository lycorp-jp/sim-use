# 073 — App control on a physical iPhone or iPad

| | |
| --- | --- |
| **Status** | Implemented. See the [action log](001-action.md). |
| **Anchor date** | 2026-12-28 |
| **Related** | [App commands](../037-app-commands/000-plan.md), [Device actions](../070-device-ui-with-frames/002-actions.md) |

## Background

The top-level commands refuse a physical device and refer the caller to
`devicectl`. But it takes a process ID to stop an app, and the list of
processes does not give bundle IDs. The caller also has to read the screen
after each launch and find out if it belongs to the app.

## Goals

- Use the same four commands, result types and failure envelope on all targets.
- Make one change at most. A lost reply does not mean the change failed.
- Keep device checks separate from the ability to read screen positions.

## Decisions

| Question | Decision | Reason |
| --- | --- | --- |
| Which apps? | Ask for all apps. | The default list omits apps not installed by a developer. |
| Which process? | Match the installed bundle directory to the parent of the executable. | Names collide. Extensions live in subdirectories. |
| How to stop? | Recheck the target, send one termination request, then check for exit. | The PID can change. Never follow a replacement process. |
| How to restart? | Let the launch command stop the old app. | A second launch after a timeout could erase new state. |
| What to install? | A device build, already signed. | The tool must not choose a team or change a signature. |
| Reset crash detection? | Refuse on a device. | There is no persistent device tracker to reset. |

## Verification

Test the mapping with recorded shapes and synthetic identities, including
ambiguous paths, a process replacement, a missing result and a failed read.
Check the four commands with the Playground on an iPhone and an iPad. Compare
the returned PID to the process of the first screen. Do not log the list of
apps on a person's device.
