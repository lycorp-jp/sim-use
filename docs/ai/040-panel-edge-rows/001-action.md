# 040 — Sheet edge checks — Action log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-25 | Checked a row across a bar and the last row of a clipped column. | [Investigation](000-investigation.md) |

## Outcome

`CutOffElements.find` uses frames collected during the existing walk.
A hidden row that returns itself is left out only if the next visible
row is covered by a wider group overlapping the hidden row, and the
following row is reachable. All three must have equal-sized frames in
one column at a regular interval. The group comes from the existing
tree. This inference needs no additional accessibility requests.

A clipped start can lead into a run of visible elements ending with
the last element in the list. In that case the reader checks the last
frame against the column's geometry and tests its centre if it matches.
This costs at most one more frame and one more hit-test within the
existing 200-element limit. Cancellation, keyboard exclusions and
handling of requests that receive no answer still apply.

## Verification

Count the Playground's row events after tapping the number offered by
the tool. If the row has no number yet, scroll towards it and read again.
On the iPad mini running iOS 26.5, Option 15 in the scrolled sheet went
from zero hits in five trials to five in five. Each trial now needed one
swipe. From the top, Option 28 stayed at five hits in five trials. The
baseline no longer needs the iPad exception for Option 15.

After the fixed drag in the investigation, the old build offered Option 29
and missed once in one trial. On five repeats with the change, the row was
absent at the edge and reappeared after one more swipe. All five taps at
y = 861 reached Option 29.

The two baseline scenes each found 16 of 16 required elements on both
devices. The iPad mini received 14/14 and 15/15 taps. The iPhone 17 Pro
on iOS 26.5 received 15/15 and 16/16. No unwanted row or wrong target
was recorded in either scene.

## Limits

Neither check tries to reconstruct the panel bounds. Uneven rows, a bar
missing from the tree or a different element after the column can leave
too little evidence. The normal centre check still applies at transitions
between visible and hidden elements.
