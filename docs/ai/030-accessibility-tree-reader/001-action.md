# 030 — Read the iOS Simulator screen with requests of our own: Action log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-25 | The reader, on the idb that was already pinned. | [Plan](000-plan.md) |
| 2026-12-25 | A review found that the orientation check before an action could wait two times. It waits one time now. | [Plan](000-plan.md#change-of-behavior-a-request-without-an-answer) |
| 2026-12-25 | Merged the web elements step (028). A request of its list without an answer fails the read too. Any other failure of the list keeps the tree. | [028](../028-web-visible-elements/000-plan.md) |
| 2026-12-25 | Merged the cut-off elements step (031). Its requests follow the same rule. Measured the time. | [031](../031-cut-off-elements/000-plan.md) |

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

- **Time.** Seconds for a whole command, as the median and, in brackets, the 95th
  percentile. "Direct" is with `SIM_USE_NO_DAEMON=1`. "Requests" are all
  accessibility requests of one command, with the hit-tests. The old side is `main`
  at `b0e172a`, the new one is this change merged with it.

  | Device | Screen (elements) | Command | Daemon: before | Now | Change | | Direct: before | Now | Change | | Requests |
  | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
  | iPhone 17 | Settings (19) | `ui` | 0.38 (0.40) | 0.38 (0.40) | 0.00 | 0% | 0.89 (0.92) | 0.88 (0.91) | -0.01 | -1% | 94 → 70 |
  | iPhone 17 | Settings (19) | `ui --json` | 0.40 (0.41) | 0.39 (0.40) | -0.01 | -2% | 0.92 (0.99) | 0.89 (0.96) | -0.03 | -3% | 159 → 70 |
  | iPhone 17 | Settings (19) | `tap` | 1.69 (2.44) | 1.68 (1.75) | -0.01 | -1% | 1.90 (1.95) | 1.88 (1.96) | -0.02 | -1% | 282 → 210 |
  | iPhone 17 | `dense-controls` (79) | `ui` | 0.79 (0.82) | 0.72 (0.73) | -0.07 | -9% | 1.33 (1.38) | 1.24 (1.32) | -0.08 | -6% | 758 → 404 |
  | iPhone 17 | `dense-controls` (79) | `ui --json` | 1.01 (1.17) | 0.80 (0.81) | -0.21 | -21% | 1.53 (1.76) | 1.32 (1.39) | -0.21 | -14% | 1471 → 404 |
  | iPhone 17 | `dense-controls` (79) | `tap` | 2.03 (3.23) | 1.88 (1.92) | -0.15 | -7% | 2.96 (3.05) | 2.78 (2.97) | -0.18 | -6% | 1751 → 946 |
  | iPhone 17 | `sheet-scrolled` (21) | `ui` | 0.47 (0.60) | 0.46 (0.59) | -0.01 | -3% | 1.00 (1.09) | 0.98 (1.04) | -0.01 | -1% | 113 → 74 |
  | iPhone 17 | `sheet-scrolled` (21) | `ui --json` | 0.50 (0.51) | 0.48 (0.60) | -0.02 | -5% | 1.03 (1.11) | 0.99 (1.08) | -0.04 | -4% | 204 → 74 |
  | iPhone 17 | `sheet-scrolled` (21) | `tap` | 1.82 (1.83) | 1.80 (1.82) | -0.02 | -1% | 2.21 (2.29) | 2.20 (2.27) | -0.02 | -1% | 339 → 222 |
  | iPhone 17 | `web-view` (28) | `ui` | 0.58 (0.71) | 0.58 (0.70) | 0.00 | 0% | 1.08 (1.15) | 1.07 (1.11) | -0.01 | -1% | 269 → 238 |
  | iPhone 17 | `web-view` (28) | `ui --json` | 0.62 (0.63) | 0.59 (0.61) | -0.02 | -4% | 1.13 (1.15) | 1.06 (1.14) | -0.07 | -6% | 446 → 238 |
  | iPhone 17 | `web-view` (28) | `tap` | 2.00 (2.13) | 2.00 (2.12) | -0.01 | 0% | 2.48 (2.57) | 2.48 (2.53) | 0.00 | 0% | 807 → 714 |
  | iPad mini | Settings (33) | `ui` | 0.82 (0.89) | 0.77 (0.87) | -0.05 | -7% | 1.31 (1.36) | 1.25 (1.32) | -0.06 | -5% | 795 → 502 |
  | iPad mini | Settings (33) | `ui --json` | 1.04 (1.06) | 0.85 (0.87) | -0.19 | -18% | 1.51 (1.59) | 1.32 (1.39) | -0.19 | -12% | 1490 → 502 |
  | iPad mini | Settings (33) | `tap` | 2.16 (2.38) | 2.05 (2.09) | -0.11 | -5% | 2.98 (3.09) | 2.85 (2.91) | -0.13 | -4% | 1835 → 1213 |
  | iPad mini | `dense-controls` (94) | `ui` | 0.61 (0.80) | 0.55 (0.65) | -0.06 | -10% | 1.11 (1.14) | 1.04 (1.13) | -0.07 | -6% | 717 → 365 |
  | iPad mini | `dense-controls` (94) | `ui --json` | 0.82 (0.84) | 0.62 (0.63) | -0.20 | -25% | 1.32 (1.39) | 1.10 (1.19) | -0.22 | -17% | 1416 → 365 |
  | iPad mini | `dense-controls` (94) | `tap` | 2.09 (2.11) | 1.97 (1.98) | -0.12 | -6% | 2.32 (2.35) | 2.17 (2.24) | -0.15 | -6% | 1622 → 826 |
  | iPad mini | `sheet-scrolled` (18) | `ui` | 0.38 (0.39) | 0.37 (0.38) | -0.01 | -3% | 0.87 (0.90) | 0.85 (0.97) | -0.02 | -2% | 167 → 128 |
  | iPad mini | `sheet-scrolled` (18) | `ui --json` | 0.41 (0.42) | 0.38 (0.47) | -0.03 | -7% | 0.90 (0.94) | 0.87 (0.94) | -0.02 | -3% | 260 → 128 |
  | iPad mini | `sheet-scrolled` (18) | `tap` | 1.68 (1.74) | 1.67 (1.72) | -0.01 | -1% | 1.88 (1.95) | 1.86 (1.91) | -0.02 | -1% | 501 → 384 |
  | iPad mini | `web-view` (22) | `ui` | 0.50 (0.52) | 0.49 (0.51) | -0.01 | -2% | 0.99 (1.01) | 0.97 (1.06) | -0.02 | -2% | 246 → 221 |
  | iPad mini | `web-view` (22) | `ui --json` | 0.54 (0.65) | 0.52 (0.54) | -0.02 | -4% | 1.04 (1.08) | 1.00 (1.07) | -0.04 | -4% | 376 → 221 |
  | iPad mini | `web-view` (22) | `tap` | 1.90 (1.94) | 1.90 (1.96) | 0.00 | 0% | 2.29 (2.39) | 2.27 (2.47) | -0.02 | -1% | 738 → 663 |

  - The gain grows with the number of elements that a read visits. On the screens
    with many of them, `ui --json` takes 0.19 to 0.22 s less, `ui` 0.05 to 0.08 s
    and `tap` 0.11 to 0.18 s. On the small screens and the web page the difference
    is 0 to 0.07 s.
  - The time falls much less than the number of requests, because a request for the
    values of an element is fast and most of the time is in steps that did not
    change. For a direct `ui --json` of `dense-controls` on the iPhone, the read of
    the tree went from 144 to 87 ms and the deep read from 380 to 232 ms. The
    simulator lookup (100 ms), the check of the displays (230 ms) and the
    calibration (128 ms) are the same in both builds.
  - Method: iPhone 17 and iPad mini, iOS 27.2, on one Mac with no other build or
    test. The two builds ran in turn on the same screen, 12 to 15 times each after
    two runs that do not count. Both daemons stayed alive, and before each run the
    executable of the daemon was checked. The first command after a change of the
    daemon takes about 0.12 s longer, so a run that does not count came first.
    With so few runs, the 95th percentile is the slowest run, so it shows single
    slow runs of both builds.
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
