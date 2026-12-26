# 060 — Action log

## 2026-12-26

Tested with `9bde0b8` on an iPhone Duo, iOS 27.2, with the location alert of
Maps. Each run closed the alert before the next one. Closed alerts, and correct
answers for `ui --point`:

| Open Duo | `landscape-left` | `landscape-right` |
| --- | --- | --- |
| Label | 2 of 2 | 2 of 2 |
| Alias | 2 of 2 | 2 of 2 |
| Visible point | 2 of 2 | 2 of 2 |
| `ui --point` at the left end, the middle and the right end of the button | 2 of 2 rounds | 2 of 2 rounds |

`ui` gives the "Don't Allow" button the frame `(332,416 288x48)`, as in the
screenshot. Before the change (`19efa08`), one label tap for each side reported
success and left the alert open.

No change elsewhere:

- The first page of Settings, open, both landscapes: the same output as
  `19efa08`, and a tap on a row opened it.
- The alert on the open Duo in portrait: the same output. It was not tapped.
- The alert on the closed Duo in landscape: one label tap for each side closed it.

The unit tests use the raw frames of these alerts. In all 8 raw trees from the
open Duo in landscape the root was 466x678. In portrait it was 669x951 once and
466x678 twice.
