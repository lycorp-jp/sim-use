# 030 — Read the iOS Simulator screen with requests of our own: Action log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-25 | The reader, on the idb that was already pinned. | [Plan](000-plan.md) |
| 2026-12-25 | A review found that the orientation check before an action could wait two times. It waits one time now. | [Plan](000-plan.md#change-of-behavior-a-request-without-an-answer) |
| 2026-12-25 | Merged the web elements step (028). A request of its list without an answer fails the read too. Any other failure of the list keeps the tree. | [028](../028-web-visible-elements/000-plan.md) |

## Outcome (as of 2026-12-25)

`TranslatorClient`, `AccessibilityTreeReader` and `AccessibilityRead` are in
`Sources/iOSSimBackend/A11y`. The patches `test-client`, `remote-content-token`,
`batch-attributes`, `activation-point` and `tree-cycles` are gone.
`display-routing.patch` keeps only the part for touches (010). `PlatformElementStore`
(021) is gone too, because a read makes no Mac elements.

`Package.swift` links `LinkerStubs/AccessibilityPlatformTranslation.tbd`: the stub
of idb does not list two classes that the reader uses.

## Results

- **Output.** Each scene of the UI baseline (016) was read with the old build, the
  new one and the old one again, as `--json --no-raw` and `--json`: 21 scenes on an
  iPhone 17 (iOS 27.2), 22 on an iPad mini (iOS 26.5) and 19 on an iPhone Duo. Each
  read of the new build is equal to an old read in all fields. Not compared: the
  process id, the clock and the order of the traits.
- **Not in the baseline, also equal.** Safari and Settings on the iPhone Duo,
  Settings and Calendar on the iPad in portrait and landscape, Control Center, the
  home screen, a system file picker, and a read after a crash of SpringBoard.
- **Requests.** One request for each element. The old build used two for the
  compact output and four for the full one.

  Requests that read the trees, for all scenes of the baseline before 028 (the hit-tests that find missing elements are not in these numbers):

  | | Scenes | Output | Before | Now |
  | --- | --- | --- | --- | --- |
  | iPad mini | 22 | `--json --no-raw` | 2638 | 1339 |
  | | | `--json` | 5209 | 1339 |
  | iPhone Duo | 19 | `--json --no-raw` | 1890 | 960 |
  | | | `--json` | 3736 | 960 |

- **After the merge of `main`** (028 and the new type names). All scenes, with the
  web scenes of 028, are equal again on the iPhone 17 (25) and the iPad mini (26).
  The old side was a build of 028 before that merge.
- **No answer** (accessibility service stopped with `SIGSTOP`). The new build fails
  after 5.3 s and says why. The old one failed after 5.5 s with "No translation
  object". A tap at a point after a `ui` took 5.8 s; the old build took 11.2 s. Both
  gave the same warning and sent the tap.
- **Roles.** All 322 combinations of role, subrole and remote content give the
  values that the framework gives. The steps of 021 in the daemon give the new
  roles.
- **iPhone Duo suites.** 46 of 49 tests pass. The old reader has two of the three
  failures too, on the same simulator: `S5-001` records the size of the other panel,
  and `--full-resolution` gives a landscape image of the cover in two orientations.
  The third is the display that sometimes does not switch
  ([010.006](../010-display-routing/006-transient-fold-black-screen.md)).
  `FoldTests` passed when it ran again.

## Things to know

- An element from the grid of hit-tests needs its activation point too. The first
  version left it out, and only the system file picker showed that. A unit test
  covers it now.
- `try?` and `catch` hid a missing answer in several steps after the tree.
  `AccessibilityRead` records it outside of them, so a new step cannot hide it.
- To compare scenes after tests that type, set `AutomaticMinimizationEnabled` back
  (see the README of the baseline). Without the software keyboard,
  `ios-sheet-keyboard` does not start.
- After a crash of SpringBoard, the iPad simulator did not rotate until it was
  restarted. That is a fault of the simulator: both builds read the same screen.

## Deviations from plan

None.
