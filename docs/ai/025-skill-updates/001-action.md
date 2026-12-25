# 025 — Keep installed skills in sync with the CLI

> Updated 2026-12-25. The registry moved to ~/.sim-use and release stamps
> now include a source digest. See [release integrity](002-release-integrity.md).

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-25 | Added installation receipts, release checks and migration for nine existing releases. | [Plan](000-plan.md) |

## Outcome (as of 2026-12-25)

The macOS entry point checks once per ordinary invocation. The hot path reads
a small registry without a lock. With no registry it checks for the two
built-in directories and leaves an empty home alone. Top-level init, daemon
management, help and version queries bypass the check.

In Sources/SimUse/Skills, SkillRegistry serializes writers, SkillTree verifies
and exchanges directories, and SkillUpdater applies the version and location
rules. A receipt stores one digest covering sorted relative paths and file
contents. An extra file changes the digest. Unknown directories, edited files
and links stay in place. Only a terminal can consume the reminder. Explicit
installation and removal still work when the registry is unavailable.

The first migration recognizes the exact trees from v0.9.0 through v0.16.1.
The fingerprint algorithm is recorded beside the table in SkillTree.swift.
Future installations use their own receipts. To handle a linked home directory,
resolve HOME with realpath before checking the path below it. On macOS a
Foundation URL may otherwise preserve the /var alias for /private/var.

The release driver synchronizes skills before building. Both a compile-time
flag and a matching stamped resource are required. The stamp is written only
to the staged upstream stable release before notarization. A reused build
loses any stale stamp, even if its binary carries the flag.

## Verification

- Ran the focused InitTests, SkillUpdateTests, ReleaseVersionTests and
  ReleaseScriptTests suites. All 31 tests passed.
- Used isolated homes, a debug CLI with a synthetic release version and a stub
  adb. All nine historical trees upgraded to the bundled files. Twelve
  invocations with up to six concurrent processes left one complete copy and
  a matching receipt. A read-only configuration retried after access returned.
- Checked both resource layouts. A second build with the same version, a
  matching resource stamp and only a runtime flag left a legacy copy intact.
  Checked terminal hints and JSON in a pseudo-terminal.
- Timed 60 fresh processes per case on the same debug binary, interleaved after
  five warm-ups. A deliberate parser error excluded device work. Median wall
  time was 15.45 ms without the stamp, 15.55 ms with an empty home and 15.67 ms
  with two current installations. These measurements include startup noise.
  The unstamped control also checks the resource stamp.

## Deviations from plan

The receipt combines the file list and contents into one digest. This keeps
the registry small while detecting additions, removals and renames.

## Open questions

No real release, signing, notarization or device tests were run. The advisory
lock coordinates CLI writers. An external editor can still race the final
content check. A hard kill can leave a hidden staging directory beside the
client copy. Recovery uses the active directory and the two receipts.
