# 059 — Read the orientation from simctl

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-26 |
| **Related** | [Landscape alert](../058-landscape-alert/000-plan.md), [Display routing](../010-display-routing/000-plan.md) |

## Problem

Two cases send a tap to the wrong place on a landscape screen:

- **A.** The page has no readable element, for example some web pages. The
  hit-tests cannot tell the two landscapes apart. CoreDevice has no answer
  for many simulators, so the orientation was a guess with a warning. A wrong
  guess turns the tap by 180 degrees.
- **B.** The app ends while a system alert is open, and starts again. The
  whole tree of the next alert is then marked as portrait. A label tap works,
  but a tap at the point seen in the screenshot reports success and misses,
  without a warning.

## Decision

`simctl io <udid> enumerate` prints the interface orientation of each screen.
Ask it when CoreDevice does not report the rotation.

- **A.** Use the answer in place of the guess. The guess and its warning stay
  when there is no answer, or when the answer does not fit the size of the tree.
  This also holds for a scene that does not fill the display.
- **B.** Extend the check of 058 to a root with the portrait size. When there
  are buttons and all texts are taller than wide, ask for the orientation.
  Only a landscape answer changes the tree. Without an answer the tree stays as
  it is, with the same warning as a guess. A hit-test cannot prove this case,
  because the frames of a real portrait screen are correct too.

One text must be at least 100 pt tall. A short text such as "0" is taller than
wide on an ordinary page.

**Which line counts.** Only a screen with `Screen Type: Integrated`. Other
screens are `Ambiguous`. The text does not tell which of two integrated screens
hosts the app, so all of them must give the same orientation. On the iPhone Duo
they always did.

**Cost.** About 0.15 s, only in the two cases. The limit is 5 seconds, the
same as for CoreDevice, because a call can be slow on a very busy Mac. After
that there is no answer.

**Not chosen:** compare the size of the tree with simctl on each read. It adds
0.15 s to each read, and only alerts are known to need it.

A tap by coordinates needs no extra read of the tree. If the last `ui` does
not match the screen, the tree is read anyway, and the check runs there.
