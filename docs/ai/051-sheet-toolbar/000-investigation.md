# 051 — Missing controls in a sheet toolbar

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-25 |
| **Related** | #187 |

## Reproduction

Use Xcode 27.2 and an iPhone Duo simulator on iOS 27.2. With Device Hub
closed, unfold the simulator, rotate it to landscape-left and launch the
SwiftUI example from #187. Present the sheet and inspect the same screen
with and without point sampling:

```sh
sim-use tap --label 'Show Sheet' --device "$U"
sim-use ui --max-probes 0 --json --device "$U"
sim-use ui --json --device "$U"
sim-use ui --point 200,48 --device "$U"
sim-use ui --point 750,48 --device "$U"
sim-use tap --label Cancel --device "$U"
```

## Evidence

On `b3dc4c1` the default outline listed the empty bar and the sheet body.
The two point queries found Cancel and Save. A label tap failed twice. A
tap at the verified Cancel position dismissed the sheet both times. In
portrait, the buttons and title appeared under `PopoverDismissRegion`
with `synthesized: true`. The `raw` array in the response includes the
results of point sampling, not just the initial accessibility tree.

## Hypothesis

The dismiss region comes before the empty bar and extends one screen
past each edge. On a 951 x 669 scene, a 160 x 80 grid starts with 468
cells for this group alone. A search with the default budget of 300 can
miss the toolbar and leave no probes for the bar itself. The application
frame can be portrait even when the child frames are landscape.

## Verification plan

Compare the inner display in both orientations, the cover, a standard
sheet on an iPhone 18 Pro and a 386-point sheet with the keyboard hidden
and shown. Count the point requests and check the screen after each tap.
Do not change the search order of the grid or increase its budget.

## Root cause

Confirmed on `c766fb8`. With `--max-probes 0`, both the dismiss region
and the bar are empty on the Duo. On the inner display in landscape,
the 300 attempts in the dismiss region return either no element (247)
or the region itself (53). The second group gets no probes. On an iPhone
18 Pro, a sheet with a 386-point detent also uses all 300 attempts. The
search finds the title and Save, but not Cancel, with or without the
software keyboard. The missing items respond to hits inside the bar.

## Decision

Reserve up to three probes from the existing budget. Run the same grid
first, then check only the gaps at the sides and centre of the bar.
Keep the grid's hits under their original parents. Require a matching
process, role and frame before adding a hit. Do not use the localized
name of the bar or its actions to identify it.
