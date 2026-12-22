# 017 — Verify numbered targets before pressing: Action log

## Timeline

- 2026-12-23: Reproduced stale hits with two buttons. Added a shared
  verifier and retained source indices through both visual sorts.
- On the simulator the source order itself followed position. Tightened
  the repeated-control check to compare the other entries too.
- Review exposed two observable replacements. A layout reused the same
  ID for a differently named action. In another case only the surrounding
  group titles changed. Both point and full reads now require the same
  name for a matching ID. Repeated targets also compare the region kind
  and title preserved in each cached entry.

## Outcome (as of 2026-12-23)

The public outline keeps its visual order. Full reads cache an application
identity, original indices, control identifiers and state tags with the
existing geometry. A successful write returns the same snapshot UUID in
JSON. A failed write attempts to invalidate the previous file. Legacy files
can still be decoded but numbered presses require another read.

A point hit can confirm a unique target at the original center on iOS.
The existing point query still obtains the routing and calibration tree.
It skips the full outline's recovery probes. A miss may cost two queries.
Android compares the rendered bridge tree on every numbered press.
The check does not replace aliases or repeat input. A refusal includes a
read-again hint and up to four live candidates with positions.

## Verification

Local build and unit tests passed (1,887 tests initially, 1,889 after
adding the two review regressions). Seven iOS E2E filters passed (57 tests),
including a numbered tap that verifies the public snapshot ID and
checks that the cache stays unchanged. Five
Android E2E filters passed (15 tests), including a numbered list target
that also checks the cache after dispatch.

The local fixture uses two native buttons. Each handler writes a distinct
key to a file inside the app. Read the left button's number, optionally
exchange the frames without a new `ui`, press the number, then read the file.
A successful exit by itself is insufficient. A separate control changes
only a neighboring status label. A silent variant updates the file without
changing any label. The test checks that the cache bytes stay unchanged.

On iPhone 16 Simulator (iOS 26.5) and the Android API 36 emulator, the
baseline hit the wrong button on all five swaps per platform with distinct
IDs. The new check followed all five on each, and followed all three swaps
per platform with distinct names and no IDs. The controlled stationary
check succeeded on each platform. Each platform refused a swap with a
changed status label. Each also refused a stationary button when only
that label changed. In the silent variant,
Android detected the swap through the source indices. iOS returned the
same entries in the same order and hit the wrong button once in one trial.

After the review fixes, the fixture changed Save to Delete without
changing the ID. On both platforms the old number was refused at the
original position and after a move. The hit record stayed unchanged.
A fresh read allowed the intended Delete action. In a separate check,
each platform still hit the correct Save button in two stationary and
two swapped trials with distinct IDs. The iOS tap suite (14 tests) and
Android tap and describe suites (7 tests) passed again.

Median command wall time on the simulator changed from 658 to 681 ms for
stationary buttons and from 686 to 969 ms for moved buttons (four trials
per case). Android changed from 254 to 188 ms and from 206 to 184 ms
respectively (five trials). Shared-host load varied during the runs.
The small samples do not support a speedup claim.

## Deviations from plan

The context check for repeated labels is stricter than comparing their
frames alone. See the amendment in [the plan](000-plan.md).

## Open questions

A point hit cannot see a second copy that appeared elsewhere. No observation
can distinguish an invisible exchange of identical controls or prevent
movement after the last read. A repeated identifier is not sufficient
evidence to follow a moved control.
