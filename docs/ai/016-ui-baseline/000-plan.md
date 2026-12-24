# 016 — UI baseline: Plan

| | |
| --- | --- |
| **Status** | In progress |
| **Anchor date** | 2026-12-23 |
| **Primary PRs** | (fill in as they merge) |
| **Related** | [003-e2e-confidence-suite](../003-e2e-confidence-suite/000-design.md), issues #89, #97, #160, #182, #186, #187, #192 |

## Background

The code that reads the screen is about to change a lot. The present tests cannot show if such a change is good:

- The E2E suites check that a verb works on a few elements. They do not check that `ui` finds all elements, or how accurate the frames are.
- The search for the children of collapsed containers has fixed limits: a container of at least 100x30 pt, a gap of at least 60 pt, 300 probes. Its tests use synthetic trees, so no test covers a real screen at those limits.
- Neither Playground has a web view, and no scene has images.
- The screenshot tests check the file header and the size, not the picture.
- There is no record of the speed. `SIM_USE_PERF` prints stages, but nothing compares two builds.

## Goals

- Score completeness, names, frames and tap delivery on real screens, and measure the time of each step.
- Compare two builds with one command.
- Score other tools on the same screens, through a small adapter.

**Non-goals:** a gate in CI, a scheduled run, or a replacement for the verb suites.

## Design

`e2e/baseline/` has the runner (Python, standard library only, like `e2e/agent-evals/`). The Playground has the scenes. The contract between them, and the adapter interface, are in [e2e/baseline/README.md](../../../e2e/baseline/README.md), which is kept current.

The work has these parts. The first one fixes the contract, and the others are independent of each other:

| Part | Content |
| --- | --- |
| A | Contract, runner, `compare`, and one iOS scene (icon sizes, collapsed containers) |
| B | iOS native: dense controls, images, sheets and other layers, custom keyboards; small iPhone, iPad, iPhone Duo, landscape |
| C | Web content: one page in `WKWebView`, Safari and the Android `WebView` |
| D | Android native: small controls, images, layers, rotation, constant animation, large hidden subtrees |
| E | Screenshots and video: content, orientation, lost frames, delay |
| F | First results of the last release and `main` |

## Alternatives & decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| The app writes the answers from layout and touch handlers | Expected values in the test; the raw accessibility tree | Fixed values break on each device size. The accessibility tree is the input of the code under test, so an element that is missing there is missing in the answers too. |
| Scores for each element | Pass or fail for each scene | A rewrite can win some elements and lose others. One result for a scene hides that. |
| Python runner that starts a binary | Swift Testing suites | The same scenes must run against an installed release and against other tools. |
| `frame` and `visible` | One frame | A 12 pt icon in a 44 pt button has two correct frames. |
| `false-tap` and `wrong-target` apart from `tap-failed` | One tap failure | Only an error tells the caller that something is wrong. |
| Known problems stay in the scene, with an issue | Leave them out until they are fixed | The scene then shows the fix, and nobody has to remember it. |

## Verification plan

- `make test` runs the unit tests of the scorer (`BaselineScorerTests`).
- For each scene: a run with sim-use, a check of the answers against a screenshot, and one deliberate error (a wrong frame or a tap that is not sent) that the score must show.

## Amendments

- 2026-12-23: Android native scenes use the same element and event format in screen pixels. A launch ID rejects stale answers. For `read_after_tap`, take the first snapshot before any event or answer check. Checking the app first would give the tool time to refresh. Keep the tap response and the next snapshot separate so that a correct action report cannot hide a stale read.
- 2026-12-23: The debug Android WebView loads the selected page over a temporary loopback mapping. Use the app's viewport origin and the page's pixel ratio instead of a screenshot to place CSS rectangles. Keep the first read on each fresh page, even if the tool reports only the container.
- 2026-12-23: The iOS native scenes have one state each: another scroll position or overlay is another scene. Orientation and simulator types are fields in `scenes.json`, so one run covers what the device can show.
- 2026-12-23: An element that the view around it cuts off completely is `absent`, and one that shows only an edge is `optional`. UIKit leaves the rows below an iPad form sheet in the accessibility tree with their full frame, so a tool that lists them offers a tap that reaches nothing.
- 2026-12-23: The web scene is one page that the runner serves, for Safari and `WKWebView`. It reports its own layout and touches. A colored square in a screenshot gives its place on the screen, because Safari does not report that. The page also checks text input.
- 2026-12-23: A scene can change between the reading and the taps (`before_taps`). `ios-reorder` moves two pairs of buttons, with and without a touch of the tool. `@N` taps the wrong button there and reports success. That is by design (a cached coordinate), and the scene now shows what a safer reference would gain and cost.
- 2026-12-23: A second web page, `icons.html`, has scattered small icons. On `page.html` sim-use found all icons, but partly by luck. The search tests the center of a cell. When WebKit returns an element that is already known, the search drops the cell and does not divide it, so another icon in the same cell is lost. A larger probe budget alone did not help (2,000 instead of 300). In an experiment that divided such cells, sim-use found all 35 icons in Safari (32 before) with 271 probes instead of 130. `ios-small-icons` did not change, because its limits are different.
- 2026-12-23: With #218, `@N` follows the buttons of `ios-reorder` and `ios-reorder-by-tap`, so their known problems are gone. A wrong target there is an error again.
- 2026-12-23: A touch can arrive after the runner stopped waiting. It then counted for the next tap: one late touch gave a false tap and a wrong target. The runner now waits up to 8 s, and only a tap that nothing receives waits that long.
- 2026-12-24: `compare` now uses the number of operations and not the time. The time of a command is mostly the number of queries times the latency of the simulator, plus pauses, and only the counts and the requested pauses come from our code. Times needed an idle machine for hours. sim-use counts with `SIM_USE_STATS=1` in a task-local value, so commands that run together do not mix. The switch is part of the daemon request, because a running daemon has the environment of the client that started it. CPU instructions were not an option: sim-use mostly waits for the simulator. The counts do not show when one query becomes slower, so times stay in the result, for a run on an idle machine before a release.
- 2026-12-24: The first results of `main` (part F) are in [001-first-results.md](001-first-results.md): one round on iOS 26.5, on iOS 27.2 with `--no-wait`, and on Android. They record results and operations, not times.
