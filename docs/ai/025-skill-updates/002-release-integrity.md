# 025 — Release integrity and local state

## Why the version alone is insufficient

A bundle with a valid version and SKILL.md can still be missing a reference.
Verifying the staged copy against that bundle would reproduce the omission.
Once the receipt advanced, repairing the bundle would leave the installed copy
incomplete until the next upgrade.

The release driver now runs scripts/stamp-skill.py with Python 3. It compares
the staged files to skills/sim-use in the checkout and records the expected
digest and version in skills/release.json outside the copied directory.
SkillUpdater verifies the source against that digest before installing or
saving a pending receipt. On failure the next ordinary command can retry.

## Local state and links

The registry contains machine-specific paths. Syncing it with dotfiles can
import another machine's installation history. Use the same local state root
as OutlineCache and BridgeSession. The registry and lock live directly under
~/.sim-use, alongside the per-device directories.

Resolve HOME once. A link at .sim-use, skills.json or skills.lock disables
registration and maintenance. Explicit init can still install a copy. The
configuration directory is never consulted. Client paths have a separate rule
because external tools may own any part of an installation. Reject every link
below HOME on the way to a client copy, even one pointing inside HOME.

## Verification on 2026-12-25

All 35 focused tests passed. With a staged debug CLI and isolated homes,
removing references/pitfalls.md left the old tree intact. Restoring the file
allowed the next command to upgrade it. A linked .config remained empty while
registration and upgrade succeeded. Links at all three state paths stayed
untouched. All nine legacy upgrades, concurrency, resource layouts, terminal
output, read-only state and the same-version development control passed again.

Repeating the original 60-process measurement gave medians of 16.62 ms without
a stamp, 16.64 ms with an empty home and 16.73 ms with two current copies.
The spread in process startup time exceeds the observed differences.
