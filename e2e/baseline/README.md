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

For a new iOS scene, subclass `BaselineSceneController` (`Playgrounds/iOS/SimUsePlayground/Baseline/`), call `register` for each element, add the screen `baseline-<scene>` to `ContentView.swift` and add the entry to `scenes.json`.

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
- `area` is the part of the screen that belongs to the scene. The runner ignores elements outside it, in the answers and in the readings.
- `frame` is the area that accepts touches. `visible` is the drawn part when that is smaller, and a tool can report either one.
- `expect` is `listed`, `absent` (hidden from accessibility on purpose) or `optional` (reported, not scored).
- `id` is unique in the scene. The app also sets it as the accessibility identifier when the platform has one.

`events.jsonl` has one line for each touch, `{"id": "plain-8", "time": 1782144000.123}`. `id` is absent when no element received the touch. `time` is seconds since 1970 on the clock of the host.

A known problem stays in the scene. Add the element to `known` in `scenes.json` with the problem codes and the issue or limit that explains them, `{"sheet-cancel": {"problems": ["missing"], "why": "#187"}}`. Another code on the same element is still an error, and the runner says `FIXED` when a listed code no longer occurs.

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

## Check the picture in screenshots and recordings

`capture.py` is a separate, manual test. It needs macOS, Xcode, and a dedicated
portrait-native phone simulator or emulator with the debug Playground installed.
Use a single display. For Android, start the emulator with `-no-window`, install
the APK from `scripts/build-playground-android.sh`, and put `adb` on `PATH`.
Do not use a physical device. The test restarts the Playground three times.

```bash
python3 e2e/baseline/capture.py run --device "$SIMULATOR_UDID" --bin .build/debug/sim-use --output new.json
python3 e2e/baseline/capture.py run --platform android --device "$ANDROID_SERIAL" --output android.json
python3 e2e/baseline/capture.py compare old.json new.json
```

The default is `portrait`. To test landscape, first run the portrait test,
leave the Playground open, then set the orientation and pass the expected
value. The app reports its actual orientation and screen size. A mismatch
times out. For a regular iPhone the capture remains in panel coordinates;
Android captures the rotated screen. Restore the orientation after the test.

```bash
sim-use ios rotate landscape-left --device "$SIMULATOR_UDID"
python3 e2e/baseline/capture.py run --device "$SIMULATOR_UDID" --orientation landscape-left --output left.json
sim-use app-state --reset --device "$SIMULATOR_UDID"  # the test deliberately restarts the Playground
sim-use ios rotate portrait --device "$SIMULATOR_UDID"

adb -s "$ANDROID_SERIAL" shell wm user-rotation lock 1
python3 e2e/baseline/capture.py run --platform android --device "$ANDROID_SERIAL" --orientation landscape-left --output android-left.json
adb -s "$ANDROID_SERIAL" shell wm user-rotation free  # if the emulator was unlocked
```

Pass a new output name each time. `new.media/` holds the three PNGs, the MP4,
the recorder log, the draw log and the decoded frame IDs with presentation
seconds. The Swift reader uses ImageIO and AVFoundation to read real samples;
it does not resample at a nominal frame rate. No third-party decoder is needed.

The Playground draws a 10 by 10 grid over the middle 70% of each screen axis.
Four corners are red, green, blue and yellow in reading order. The inner 8 by 8
cells carry a 16-bit launch ID and a 16-bit draw number, most significant bit
first. The lower half repeats them in inverse video. Sample cell centers, not
edges: H.264 changes colors. The expected rotation comes from the requested
orientation and the platform, never from a best fit to the colors.

- **Screenshots:** `screenshot` measures command time. `age_at_return` is the
  time from the app's draw to command return, not time since display scanout.
  The iOS simulator shares the host clock. On Android the smallest of three
  `adb` clock probes gives an offset and an error bound (half a round trip
  plus 1 ms). Omit the age when the bound exceeds 25 ms or the clock is invalid.
  On Android, show the age for diagnosis only. The clock error can hide a
  difference between two runs. Compare only the command time there.
- **Video:** the grid changes about ten times a second. `missed` lists draw
  numbers from the app log absent between the first and last observed IDs.
  This measures missed *updates*, not encoder packet loss. A draw callback is
  not proof that the compositor displayed it. Repeats are normal at higher
  capture rates. `max_gap_ms` measures intervals between changes and excludes
  the final hold. MP4 time starts at host arrival; it gives no absolute latency.
- **Exit status:** a wrong corner, corrupt code, stale picture, unknown or
  reversed ID, non-increasing PTS or frozen capture fails the run. To exclude
  near-empty samples, the timeline must span 50–150% of the five-second command
  window. Changes must span at least half the timeline on both the video clock
  and the app monotonic clock. These are validity
  checks, not performance goals. Compare lists new and resolved issues and uses
  the UI baseline's median and p95 rule only for matching conditions. Inspect
  missed updates and gaps across repeated idle runs before drawing conclusions.
