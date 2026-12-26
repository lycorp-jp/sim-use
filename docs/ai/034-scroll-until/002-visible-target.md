# 034/002 — A visible target needs no clear list

> 2026-12-26 — [004](004-around-the-list.md) replaces the rule for one clear list.

On a settings page whose sections look like separate lists, `scroll down
--until` failed with `scroll_region`, although the target was on the screen.
[ScrollEngine](../../../Sources/SimUseCore/ScrollEngine.swift) chose the area
of the swipe first, and looked for the target only inside it.

When there is no single list, the engine now looks for the target in the
visible part of the front panel, or of the screen without the keyboard. A match
that passes the same centre and edge checks as after a swipe is returned with
zero scrolls. Otherwise the `scroll_region` error stays, and no swipe is sent.

This applies only when the area is unclear and `--in` is not given. With one
clear list, a control outside it with the same label, such as a tab, still does
not count. Different front panels and a keyboard without known bounds stay
errors. iOS Simulator and Android use the same engine.

## Checks

[ScrollEngineTests](../../../Tests/SimUseCoreTests/ScrollEngineTests.swift)
covers the visible target, six cases that stay errors, and the clear list.

On an iPhone 17 Pro simulator with iOS 27.2, on a page with four sections, the
old build failed for a visible heading. The new build returned it, and two links
below it, after zero scrolls. A tap on the number of one link opened its page. A
missing label, and `scroll down` without a target, still gave `scroll_region`.
This was not run on an Android device.
