# 025 — Keep installed skills in sync with the CLI

> Updated 2026-12-25. The registry moved to ~/.sim-use and release stamps
> now include a source digest. See [release integrity](002-release-integrity.md).

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-25 |
| **Related** | [E2E confidence suite](../003-e2e-confidence-suite/000-design.md) |

## Background

The macOS installer copies the bundled skill into a client directory.
An upgrade replaces the executable and its resources. The client keeps the
old copy and can continue to teach an agent commands that have changed.

## Goals

- Update unchanged user copies on the first ordinary invocation of a newer release.
- Preserve edits, project files, externally managed links and intentional removal.
- Keep command execution, exit status and machine output independent of maintenance.
- Keep the Linux executable and the device daemon out of skill installation.

## Design

Run one check in the macOS entry point before dispatch. Skip help, version,
daemon management and top-level init. Keep init --print independent of state.
The release driver must refresh the resources. Use a build marker and a
staged release version to distinguish published builds from local builds,
previews and archives assembled with --skip-build.

Keep a small installation registry in the user's configuration directory.
On a version change, compare the directory with the fingerprint recorded at
install time. Include relative file names and contents. Exclude Python caches.
Check the entire set so that replacement cannot silently discard new user files.
Adopt pre-registry copies only at the two default locations, using fingerprints
from the nine stable tags through v0.16.1. Resolve the home directory first. Never follow links below it.
An explicit custom destination is always manual, even inside the home directory.

Serialize writers and check eligibility again after acquiring the lock.
Prepare a complete copy next to the target. Record the pending version before
an atomic directory exchange. On interruption, compare the copy with both
receipts. Keep an unrecognized copy and let the user decide.
A busy lock or unwritable registry must leave automatic maintenance optional.

## Alternatives & decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Copy on upgrade | Link to the current package | Package cleanup can break links. Clients also manage their own links. |
| Explicit release marker | Check the version string alone | A local build at a clean tag has a release version string. |
| Closed list of old fingerprints | Claim every existing directory | A user can have an unrelated or modified skill at the same path. |
| Directory exchange | Delete and copy | Readers must always have a complete directory. |

## Verification plan

Use isolated home directories for installation and maintenance tests.
Cover migration, upgrades, downgrades, links, edits, custom paths, removal,
read errors, concurrent writers, interrupted updates and output suppression.
Check release staging with fixtures. Measure the check in fresh processes.
No device or paid agent session is needed.

## Amendments

- [Implementation and verification](001-action.md)
- Updated 2026-12-25: Verify the source digest and store receipts with local state — see [002-release-integrity.md](002-release-integrity.md).
- Updated 2026-12-26: Manage only explicit Codex installations — see [003-codex.md](003-codex.md).
