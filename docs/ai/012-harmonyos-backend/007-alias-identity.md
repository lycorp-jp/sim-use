# 012.007 — Harmony alias identity and input validation

A Mate 60 Pro reused a WLAN alias on the Settings search field. A rejected scroll also replaced an unfiltered snapshot. An Android-format snapshot with the same serial redirected a real Harmony tap. The namespace parser accepted a coordinate space without a point.

The approved change scopes Harmony snapshots to the hdc server and serial. A user runs ui once after upgrade. Alias input checks the saved control against one current dump, including its window, identity, visibility and the saved point. A failed check issues no input and preserves the snapshot. Geometry reads for scroll do not publish aliases. Both type entry points use the same presence check for targeting options.

Verify the four regression tests, valid aliases including list cells and keyboard controls, the build and unit suite, then repeat the live Settings checks. The device can still change after the dump and before input.

## Review decisions

- Check keyboard coverage at the saved input point even when the control moves and its new center remains visible.
- Include the inherited host window ID and the accessibility ID in the identity. Count identity matches before comparing geometry.
- Keep hit regions for independent controls and blocking containers. A blocking ancestor can take its child's input. A known app background can remain underneath a keyboard key. A separate overlay must still prevent input.
- Compare row content for reused cells and their actions. An accessibility description can remain constant while the visible item text changes.
- Keep snapshot storage private to Harmony. The CLI JSON envelope and the Android snapshot format retain their existing schemas.

## Verification on 2026-12-08

The final `make build` and `make test` passed. The regression suite covers type parsing and direct dispatch, snapshot isolation, successful and failed scrolls, reused cells, overlays, window changes and keyboard coverage at the saved point. Two independent reviewers examined the final source and reported no open P0 or P1 findings.

On the connected Mate 60 Pro, a rejected scroll left the snapshot byte-identical and invalid type arguments exited with code 64. The phone was locked during final verification, so the original WLAN-to-search transition was not repeated on the fixed binary. The same-serial Android case uses an Android-format fixture. The iPhone simulator passed the device discovery and UI preflight.
