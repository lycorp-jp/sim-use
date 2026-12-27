# 069 — Web links with an unreachable centre

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-27 |
| **Related** | [068](../068-web-link-placement/000-plan.md) |

## Background

On the iPhone 17 Pro simulator with iOS 27.2, an embedded copy of the
Debian bug form showed 85 link occurrences across four scroll positions.
The visible elements list contained all 85. The outline had 76.
The centres of the missing links fell inside a host view along the left
edge. The page got no touch there. At another scroll position a grid
probe found Home, but both its number and label failed verification.

## Design

Reuse the role and frame from the visible list. Only when the centre
returns no object, look inside the link towards the far side of its box.
Try the nearest display edge first. A different object at the centre
is evidence of coverage. A service failure is not evidence of an empty
point. Preserve the original bounds and keep the alternate point in
the current read, separate from the public tree.

WebTargetCheck must check the candidate again for each input, including
a batch that reused the tree. Check identity, frame and a vertical
interval as in 068. An existing link can also need this search when
its centre fails the live check. Never dispatch to an unverified centre.

## Limits and verification

Four missing links on the densest sample times four directions gives
16 additional discovery probes per read. Report an incomplete search.
Allow at most four extra probes for a tap. Avoid any extra request on
a normal hit. Do not use the observed 24-point strip as a threshold.

Compare four scroll positions, two adjacent links with the same label,
a fully covered link, two desktop layouts and the requests made by each
command. Match the page's click and href. Include all four edges,
timeouts, a stale batch and budget exhaustion in tests.

## Decisions

| Decision | Reason |
| --- | --- |
| Read the label and identifier with the role and frame. | The same request supplies both. A different name at the same position must stop the search. |
| Move three eighths of the width or height from the centre. | The sample needed more than a quarter of the width. A point one eighth inside the box stays clear of the border. |
| Store the original frame as well as the corrected frame. | On a corrected page a fresh hit still returns the original frame. |
| Use the margin from [068](../068-web-link-placement/000-plan.md). | In the sample, a point 2.5 points below the middle could belong to the next link, even with the same label. Three matching hits put the tap between two points of the same link. |

The alternate path applies during recovery and during an existing
single-target check. It does not add a scan of links the tree already
has. See the [action log](001-action.md) for the remaining limitation.
