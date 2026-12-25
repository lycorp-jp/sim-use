# 047 — Limit preflight recovery to one device

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-25 |

## Background

A simulator returned `No translation object` after boot. The preflight
script had the simulator ID, yet it stopped every daemon on the host.
The retry failed and the report suggested another global stop. The
original error and its recovery instructions never reached the caller.

## Design

Use the same device ID for the UI read, daemon stop and single retry.
If the ID is missing, prompt for a device and skip the stop. Preserve
the CLI error and hint on each failing read, including errors returned
with a nonzero exit code. Avoid printing the UI payload.

## Decisions

| Date | Decision | Reason |
| --- | --- | --- |
| 2026-12-25 | Keep bridge restarts manual. | A restart interrupts other clients of the same simulator. A failed read can also recover on its own during boot. |

## Verification

Use a fake CLI to record all calls. Cover explicit and inferred IDs,
an absent ID, a successful retry and a second failure with a different
diagnostic. Keep existing success and content warning checks.

## Amendments

None.
