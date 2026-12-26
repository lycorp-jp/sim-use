# 060 — System alerts on the open iPhone Duo in landscape

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-26 |
| **Related** | [058](../058-landscape-alert/000-plan.md), [059](../059-orientation-from-simctl/000-plan.md), [010](../010-display-routing/000-plan.md) |

## Problem

On the open iPhone Duo in landscape, a system alert has its frames on the
portrait axes, like in 058. A label or alias tap reported success but did not
reach the button (0 of 4 in `landscape-left`, iOS 27.2). A tap at the visible
point did.

058 did not run there. CoreDevice gives the orientation of the inner screen, and
both callers skipped the alert check when the orientation was known.

## Decision

- Run the check of 058 also when the orientation is known to be landscape, for
  the tree and for the calibration of a coordinate tap.
- Use the panel of the open screen for the size, not the root. The root of the
  alert has the portrait size of the closed screen (466x678), not 951x669.
- The proof is the same: all texts stand upright, and one hit-test finds a
  button at its raw place.
- Use the known orientation. Do not derive the side from the order of the
  elements, and do not ask simctl.

The known orientation exists only when a simulator has more than one integrated
display and the active one is not the primary one (`RoutingDisplay.secondary`).
Today that is the open Duo. All iPads, other iPhones and the closed Duo are on
the main display, where the orientation is not known at this point and the check
runs exactly as before.

A known portrait screen, a Resize Mode session (always upright) and an ordinary
landscape page get no additional hit-test.

## Limits

- **Closed Duo.** The tree of the alert can have no elements at all, with a
  portrait root. A label tap then says that there is no such element, and a
  coordinate tap warns that the orientation is not confirmed. This change does
  not cover it.
- **An alert left open by an app that was ended and started again.** The raw tree
  then has only the status bar. The search with hit-tests adds the elements of
  the alert later, after this check. In `landscape-left` their frames are not
  converted: a label or alias tap reports success and misses. In
  `landscape-right` the buttons are not found, and a label tap says so. This is
  not new. See [061](../061-duo-unturned-tree/000-plan.md), which also replaces the
  check described here.
