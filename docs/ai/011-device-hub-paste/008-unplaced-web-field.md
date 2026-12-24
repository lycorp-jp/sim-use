# 011.008 — A focused web field without a frame

## Why Paste sent a key

In the Safari baseline, the empty Message field started at y = 390 pt. After
focus, the software keyboard scrolled the page. A point query at (112, 254)
found the editing field at (31, 238, 162, 32) on iOS 27.2 and (31, 234, 162, 32)
on 26.5. The full read still had the field and its editing traits, but not
its frame. It reported `remote_frames_unknown`.

The frame corrector could not place the remote process as a whole. It removed
all frames for that process, including that of the field. Without a frame,
Paste took the native path and sent the Application key. No menu appeared.
A touch in the field opened the callout. The same page in the Playground
kept the frame and Paste succeeded without a key.

## Decision

Only a read for Paste can verify one focused web field before the corrector
removes the unknown frames. Use the frame reported by a hit during **this**
read, not the previous outline or the point that found the field. A hit in
blank space can return a nearby field. Check two opposite corners inside the
candidate and its center with the same calibrated probe. All three must find
the same editing field in the same process. Do not infer an offset for any
other element or change the keyboard mode. The usual checks for a safe
insertion point and the origin of the menu still apply.

Only probe beside an open callout if the full tree has no editing web field.
A single hit beside the menu cannot override a rejected frame or choose
between multiple editing fields. A callout in a `WKWebView` can still hide
the field from the tree entirely. In that case the hit supplies both the
frame and the evidence for an empty value.

## Probe evidence

On iOS 27.2, the first matching sample in all five runs came from a probe at
(10.5, 512). The field it returned had frame (31, 238, 162, 32). The probe
was outside the frame. The checks at (35, 242), (189, 266) and (112, 254)
all returned the same editing field. Paste used (112, 254), not the original
center (112, 406). The page received one input event with the expected text
in each run. A separate run of the Safari baseline's `unicode-input` check
also passed. The ordinary outline still reported `remote_frames_unknown`.

On iOS 26.5, the same page returned (31, 234, 162, 32) from a probe at
(10.5, 504). All five runs produced one input event each. The software
keyboard was visible, and the hardware keyboard was disconnected at focus
and before and after Paste. An earlier attempt stopped before Paste when
the QuickPath tutorial appeared instead of the keys. The verification
script waited for visible keys on the fresh run. Paste did not change.
