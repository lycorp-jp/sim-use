# Baseline: how well does a tool read the screen?

The E2E suites in `Tests/` prove that a command works. This directory answers other questions: does `ui` find every element, with the correct name and place, does a tap on that element arrive, and how long does each step take? Use it before and after a change to the code that reads or touches the screen, or to score another tool on the same screens.

A person runs it for a specific change. It is not part of CI and it does not run on a schedule. The reasons behind the design are in [docs/ai/016](../../docs/ai/016-ui-baseline/000-plan.md).

## Run it

```bash
SIMULATOR_UDID=<UDID> ./scripts/test-runner.sh --build-only    # builds sim-use, installs the Playground
.build/debug/sim-use daemon stop --device <UDID>               # an old daemon would answer for an old build

python3 e2e/baseline/run.py run --device <UDID> --bin .build/debug/sim-use --output /tmp/new.json
python3 e2e/baseline/run.py compare /tmp/old.json /tmp/new.json
```

`run` exits with 1 when an element has a problem that `scenes.json` does not list as known. `compare` exits with 1 when something is worse. Times are comparable only between runs with no other load. `compare` does not compare them when the machine, the device or the size of the screen is different.

| Problem | Meaning |
| --- | --- |
| `missing` | The scene shows the element and the tool did not report it. |
| `misplaced` | The tool reported it by id, but its frame is somewhere else. |
| `misnamed` | The place is correct and the name is not. |
| `unwanted` | The scene hides the element from accessibility, but the tool reported it. |
| `false-tap` | The tool reported a tap that no element received. |
| `wrong-target` | A different element received the tap. A touch on the background is a `false-tap` or `tap-failed`. |
| `tap-failed` | The tool reported an error and no element received the tap. |

Times: `read_cold` is the first read after `reset`, `read_warm` the next ones, `tap` the duration of the tap command, and `tap_arrival` the time from its start until the app received the touch.

## Scenes

A scene is a screen of the Playground plus an entry in `scenes.json`. The app writes the answers, and it must not take them from accessibility: use layout (UIKit frames, `getBoundingClientRect`) and touch handlers. If it did, a bug in the accessibility path would also change the answers.

For a new iOS scene, subclass `BaselineSceneController` (`Playgrounds/iOS/SimUsePlayground/Baseline/`), call `register` for each element, add the screen `baseline-<scene>` to `BaselineScreen.swift` and add the entry to `scenes.json`. A scene has one state. For another state, such as the same content after a scroll, add another scene that opens in that state.

An entry in `scenes.json` has `id`, `platform`, `screen`, `known` and these optional fields:

| Field | Meaning |
| --- | --- |
| `orientation` | The interface orientation, with the names of `sim-use ios rotate`. The runner turns the device before it opens the scene. Default: `portrait`. |
| `devices` | The beginnings of the simulator types that the scene is for, for example `["iPad"]`. The runner says which scenes it skips. |
| `reopen` | `true` for a scene that a tap closes, such as a menu. Each element then gets a new scene and a new reading, so a tap that misses does not change the result of the next one. |

The runner deletes the files of the last run, starts the app on the screen and waits for the answers. On iOS they are in the app's data container, in `Documents/baseline/<scene>/`.

`truth.json`:

```json
{
  "schema": 1,
  "scene": "small-icons",
  "unit": "pt",
  "screen": [402, 874],
  "area": [0, 116, 402, 724],
  "elements": [
    {
      "id": "plain-8", "name": "Plain 8", "role": "button",
      "frame": [31, 124, 8, 8], "visible": null,
      "expect": "listed", "tappable": true, "tags": ["plain", "size-8"]
    }
  ]
}
```

- Frames are `[x, y, width, height]` in the coordinates that the user sees, after rotation. `unit` is `pt` on iOS and `px` on Android.
- `area` is the part of the screen that belongs to the scene. The runner ignores elements outside it, in the answers and in the readings. The app gives those the tag `offscreen`.
- `frame` is the area that accepts touches. `visible` is the drawn part when that is smaller, and a tool can report either one.
- `expect` is `listed`, `absent` (hidden from accessibility on purpose, or cut off completely by the view around it) or `optional` (counted, not scored). Use `optional` when the app does not tell accessibility what it shows, so a tool is right with and without the element, or when the middle of an element is cut off.
- `id` is unique in the scene. The app also sets it as the accessibility identifier when the platform has one.

`events.jsonl` has one line for each touch, `{"id": "plain-8", "time": 1782144000.123}`. `id` is absent when no element received the touch. `time` is seconds since 1970 on the clock of the host.

A known problem stays in the scene. Add the element to `known` in `scenes.json` with the problem codes and the issue or limit that explains them, `{"sheet-cancel": {"problems": ["missing"], "why": "#187"}}`. Another code on the same element is still an error, and the runner says `FIXED` when a listed code no longer occurs. Add `"runtime": "iOS-26"` when the problem occurs only on the runtimes that begin with it, `"devices": ["iPad"]` when it occurs only on those simulator types, and `"sometimes": true` when it does not occur in every run.

`baseline/rotate.py` turns a simulator and waits until the app reports the new orientation. Other tests can use it without a scene.

## Score another tool

Write a Python file with a class `Tool` and pass it with `--tool`:

```python
from baseline.contract import Adapter, Frame, ReadElement, TapResult

class Tool(Adapter):
    name = "other-tool"

    def read(self) -> list[ReadElement]:
        return [ReadElement(name="Plain 8", frame=Frame(31, 124, 8, 8), id="plain-8", handle=...)]

    def tap(self, element: ReadElement) -> TapResult:
        return TapResult(ok=True)
```

```bash
python3 e2e/baseline/run.py run --device <UDID> --tool other_tool.py --tool-option bin=/path/to/it --output other.json
```

- `self.device` is the UDID and `self.options` has the values of `--tool-option`.
- `read` returns every element that the tool shows to an agent, in the unit of the scene. Convert pixels before you return them. Do not remove elements or correct names.
- `handle` is for the adapter only. Put the reference there that the tool gives to an agent, and use it in `tap`, so that the score covers the tool's own way to find the element again.
- `ok` is what the tool said. The runner gets the real result from the app.
- The runner times `read` and `tap`. Keep a server or a session open in the object if the tool is used that way, and close it in `close`. `reset` must drop such state, or `read_cold` has no meaning.
- `baseline/sim_use.py` is a complete example.
