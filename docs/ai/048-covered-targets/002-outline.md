# 048/002 — Leave covered elements out of the read

[CoveredElements](../../../Sources/iOSSimBackend/A11y/CoveredElements.swift)
runs after the search for cut-off elements ([031](../031-cut-off-elements/000-plan.md)),
which cannot find these: iOS says that a row behind a floating bar is visible.

1. **Suspects.** From the frames of the tree, take each element whose tap point
   is also in a control that is not its ancestor, descendant or namesake. The
   group rule of step 1 applies. This step sends no request.
2. **Confirm.** Hit-test the tap point of a suspect and read the element that
   answers. The suspect is covered only when one of those controls answers.

A covered element goes the same way as a cut-off row: it is not in the outline,
and the note counts it. `tap --label` and `tap '#id'` say that the element is
behind another control. `scroll --until` scrolls on until it comes out.

**Limits per read.** Eight suspects, up to two requests each. The others stay
in the outline. A row with a button makes the button a suspect, although the
button is in front. So elements that are completely inside their cover are last.

**Keyboard.** Elements that are completely in the area of the software keyboard
are not checked, and an input suggestion is never left out.

## Simulator checks

iOS 27.2, iPhone 17 Pro and iPad mini, release builds before and after.

| Case | Before | After |
| --- | --- | --- |
| iPhone, three grid cells behind the tab bar | Listed | Not listed, counted in the note |
| `tap --label` on one of them | Reported success and changed the tab | Refused |
| `scroll down --until` for it | "Found" after 0 scrolls, still covered | Found after 1 scroll, and the tap opens it |
| iPad, text field behind an input suggestion | Listed | Not listed, counted in the note |

Ten apps on both devices, among them Settings, Contacts, Calendar, Reminders and
a Flutter app: only the covered elements above went away. Eleven native scenes
of the baseline find the same elements as before, and each tap that is sent
arrives.

Requests of one warm read. The other screens have the same number as before,
except one grid that scrolls by itself (one more or one less).

| Screen | iPhone | iPad |
| --- | --- | --- |
| Baseline `sheet-scrolled` | 30 → 32 | 83 → 85 |
| Baseline `menu` | 49 → 55 | 55 → 61 |
| Grid behind the tab bar | 38 → 52 | – |
| Field behind a suggestion | – | 307 → 309 |
| Settings | 33 → 37 | 118 → 120 |
| Contacts | 30 → 32 | 99 → 115 |
| Flutter app | 48 → 54 | 54 → 60 |
