# 016 — UI baseline: First results of `main`

- **Date:** 2026-12-24
- **Build:** `main` at `d54b5bc`, release build, on one arm64 Mac
- **Rounds:** one for each device. A single round cannot show how much a result varies, so do not read a difference of one element between two devices as a difference of the devices.
- **Times:** not recorded here. Other work ran on the machine (load average 15 at the start of the iOS 27.2 round and 39 at the start of the iOS 26.5 round).

## Totals

| | iOS 26.5 | iOS 27.2 with `--no-wait` | Android |
| --- | ---: | ---: | ---: |
| Device | iPhone 17 Pro | iPhone 17 | API 36 emulator |
| Scenes | 21 | 21 | 11 |
| Elements found | 422 of 449 | 422 of 449 | 222 of 222 |
| Elements with the correct name | 422 | 422 | 220 |
| Taps that arrived | 328 of 354 | 324 of 354 | 78 of 80 |
| False taps, wrong targets | 0, 0 | 0, 0 | 0, 0 |
| Text inputs that arrived | 4 of 4 | 4 of 4 | 0 of 2 |
| Elements with a known problem | 27 | 27 | 2 |
| New problems | 0 | 5 | 0 |

`ios-keypad-landscape` needs an iPad and did not run. The iPad, small iPhone and iPhone Duo have no round yet.

A tap on an element that `ui` did not find counts as not arrived. On iOS 26.5 all 26 lost taps are of this kind.

## Operations

Average for one command, over all scenes. `Settle` is the wait for the screen after a tap.

| | iOS 26.5 | iOS 27.2 with `--no-wait` | Android |
| --- | ---: | ---: | ---: |
| `ui`: tree reads, hit-tests | 1.0, 83.7 | 1.0, 85.0 | 1.0, 0 |
| `tap`: tree reads, hit-tests | 1.3, 44.8 | 1.3, 44.8 | 1.0, 0 |
| Settle: tree reads, hit-tests | 2.4, 187.2 | none | 4.0, 0 |

On iOS the wait after a tap needs four times as many hit-tests as the tap itself.

## Known problems

The 27 on iOS are the same elements in both rounds:

| Limit | Elements |
| --- | ---: |
| No search in a container lower than 30 pt | 5 |
| The search of a container is too sparse for small icons | 5 |
| One read sends at most 300 hit-tests | 4 |
| The search stops in a cell when its point returns an element that is already known | 4 |
| No search in a segmented control, only in a group | 3 |
| No search in a container narrower than 100 pt | 2 |
| A link inside a text is not in the tree, and a hit-test returns the text | 2 |
| The search of a container is too sparse for 10 px text | 1 |
| No search in a gap smaller than 60 pt | 1 |

The 2 on Android are text fields without a label on the web page. A fresh read of the `WebView` returns only its container.

## New problems on iOS 27.2 with `--no-wait`

- **`open-1` and `open-2`, tap failed, in `ios-web-view` and `ios-safari` (4).** The page has two buttons with the name "Open". sim-use refused these taps with "Cannot verify numbered target: screen changed since the last read", and nothing was tapped. With the default wait, an action reads the screen again, and the same taps arrived on iOS 26.5. The likely cause is `--no-wait`, but no round with the default wait ran on iOS 27.2 for this build.
- **`behind-8`, unwanted, in `ios-sheet-keyboard` (1).** The scorer matched an entry without a name to `behind-8`, a row behind the sheet, with a frame error of 20 pt. The scorer also accepts a match by overlap, so the result does not show that the entry is that row. It did not happen on iOS 26.5. The cause is not known.
