# 001 — Report the uncertain result of a web tap

`SideToolbar` recognizes a native address label and two vertically aligned buttons
(`ShareButton`, `OpenInSafariButton`) in the same service process, separate from
the foreground application. The root of the inner display can still have portrait
bounds in landscape. Do not infer the side from its width.

A selector supplies the toolbar from the read that found a web element. A numbered
tap can check only one point. If the last outline shows a vertical toolbar and the
point is web content, keep the hit for the coverage check and use the full live
read to verify the target and the bar. The cached outline alone never establishes
that the bar was small when the command sent input.

`IOSSimActionSettle` offers the tree it already decoded for the last read.
The screen can still be changing at the deadline. The native address label can
already show the expansion, even though the element numbers are not usable.
Skip the comparison on a read error: the previous tree could be stale.
Compare it even without an alias baseline. Require the same orientation, app and
service processes, toolbar column and address text. A height increase of more than
25% separates the observed change (about 40%) from rounding. The text can be just
the host name. This is evidence of a possible lost click, not proof of a failed
transaction. Neither the address nor the tree is added to the result.

Only an uncertain tap carries the flag across the daemon boundary. The client
reports an `ActionFailure` with `sent: true` and the observation. `--expect` has
its own decision. Coordinates lack an element, `--no-wait` and batch steps lack
a read after each tap, and long presses use a different gesture.
