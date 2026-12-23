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

Use a simulator in English: `type` presses keys, and an input method for another language changes them. For the Safari scene, open Safari once by hand and close its tips.

`run` exits with 1 when an element has a problem that `scenes.json` does not list as known. `compare` exits with 1 when something is worse. Times are comparable only between runs with no other load. `compare` does not compare them when the machine, the device or the size of the screen is different.

| Problem | Meaning |
| --- | --- |
| `missing` | The scene shows the element and the tool did not report it. |
| `misplaced` | The tool reported it by id, but its frame is somewhere else. |
| `misnamed` | The place is correct and the name is not. |
| `unwanted` | The scene hides the element from accessibility, but the tool reported it. |
| `false-tap` | The tool reported a tap that no element received. |
| `untested` | The tap that had to change the scene first did not arrive, so there was nothing to test. |
| `wrong-target` | A different element received the tap. A touch on the background is a `false-tap` or `tap-failed`. |
| `tap-failed` | The tool reported an error and no element received the tap. |
| `stale-read` | The app changed, but the first read still contains the previous control. |
| `missing-after-tap` | The app changed, but the first read lacks the new content at its expected place. |
| `read-failed` | The first read after a tap failed or timed out. The report retains the tap result. |
| `no-transition` | The expected control received the tap, but the app did not publish a new screen. |
| `wrong-text` | The tool reported that it entered the text, but the field has another value. |
| `input-failed` | The tool reported an error, and the field does not have the text. |

Times: `read_cold` is the first read after `reset`, `read_warm` the next ones, `tap` the duration of the tap command, and `tap_arrival` the time from its start until the app received the touch. `fill` is the time to focus a field and enter the text.

## Android scenes

Use a dedicated Android emulator with a software keyboard. The runner stops
and restarts the debug Playground for each scene. The build step installs
it and enables the keyboard even if the emulator has a hardware keyboard.

```bash
export ANDROID_SERIAL=emulator-5554
./scripts/build-bridge.sh
./scripts/test-runner-android.sh --build-only
.build/debug/sim-use daemon stop --device "$ANDROID_SERIAL"
python3 e2e/baseline/run.py run --platform android --device "$ANDROID_SERIAL" \
  --bin .build/debug/sim-use --output android.json
```

Use `--scene android-transition` to run only the immediate read. This scene
replaces one control with different content at the same position. The runner
calls `read` once as soon as `tap` returns, **before** it checks the event log
or waits for new answers. In the result, `tap.message` is the tool's response,
`tap.first_read` is that next snapshot, and `first_read` in `timing_ms` is
the time the read took. A tap on the wrong target is not a stale read.
The stale read is intermittent. Repeat this scene across fresh launches and
count `tap.read_problem` values, not only exit codes. A single run without
`stale-read` is not evidence of a fix.

- `android-icons`: 8, 12, 16, 24, 32 and 44 dp image buttons. Each row has
  a unique label, two equal labels and an unlabeled button. Run this scene
  again after rotating the emulator to check landscape. Restore the previous
  rotation setting afterwards.
- `android-dialog`, `android-sheet`, `android-dropdown`, `android-keyboard`:
  check the foreground and a control under the window. A covered control is
  not a tap target. The keyboard scene requires a docked IME.
- `android-static`, `android-animated`, `android-hidden`: compare the same
  250 rows without and with an indeterminate progress indicator. The last
  scene also keeps 650 invisible views attached. Check warm read times under
  the same load. The app records only targets whose centers are in the area.

Android uses screen pixels. For native scenes the app writes `files/baseline/truth.json` and
`events.jsonl` in its private data directory. `adb run-as` reads these files.
The launch ID must match on every record. Android does not report `tap_arrival`:
the emulator clock can differ from the host clock.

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

`events.jsonl` has one line for each touch, `{"id": "plain-8", "time": 1782144000.123}`. `id` is absent when no element received the touch. A line with a `value` is the new text of a field and not a touch. `time` is seconds since 1970 on the clock of the host.

### Web scenes

An entry with `"web": true` shows `web/page.html`, in Safari (`"screen": "safari"`) or in a web view of the Playground. The runner serves the page. The page reports its own layout, taps and input values. The same page must work everywhere.

Elements take their attributes from `data-id`, `data-role`, `data-expect` and `data-input`. Their rectangles are relative to the viewport. On iOS the runner finds a colored square at the top left of the page in a screenshot to locate that viewport.

For Android, add `--scene android-web-view` to the Android command above. Use
an English emulator in portrait with a current WebView. The debug Playground
loads the same page through `adb reverse`. Each launch uses a fresh loopback
server. The runner refuses to replace an existing mapping and removes its own
when it closes the page. The WebView allows only `localhost` and `127.0.0.1`
on that port, so the two frames still have distinct origins. The app writes
its launch ID, screen size and WebView origin from `getLocationOnScreen` to
`files/baseline/web.json`. The runner multiplies CSS coordinates by the page's
`devicePixelRatio` and adds the origin in pixels. It does not use a screenshot.

`data-input` (`input` in the answers) is a text to enter after the taps. Each field gets a new page, because the keyboard of the field before can move the page. The page numbers and sends each new value of the field, and the last one must be equal to the text.

#### Known Android WebView behavior

On an Android 16 emulator with bridge 0.16.2, both text fields
had empty labels in `ui`. The runner found them by position in the warm read.
On each fresh page for a field, the first `ui` returned only the WebView.
The report says `not in this reading`: no tap or text entry was attempted.
`tap.field_found` and `input.field_found` record each fresh read separately.
Only a missing field gives `missing-before-tap` or `missing-before-input`.
If the tool finds a field but the command fails, `tap-failed` or `input-failed`
still counts as a new problem.

To check this separately, open a fresh page with `WebPage.open` on the
Android emulator. Wait 0, 1 or 2 seconds before calling `ui` once. In each
case the first read gave one node. On nine more fresh pages the first read
also gave one node. A second `ui` immediately after the first returned 25
nodes in 0 of 3 trials, after 200 ms in 2 of 3, and after 500 ms in 3 of 3.
These are observations, not a wait time to use in the test. The runner does
not retry. Once the fields were available, `type` delivered both test values.
The adapter uses `paste` for non-ASCII text, which separately failed with
`clipboard_write_failed` on this emulator.

### A scene that changes after the reading

`"before_taps"` in `scenes.json` changes the scene between the reading and the tap, so the tap uses a reference that is out of date. Each element gets a new scene and a new reading, because a tool can drop its references at its first tap:

- `"trigger"`: the runner posts a notification and the app changes by itself. The tool cannot know about it. The scene passes the action to `onTrigger`.
- `"tap:<id>"`: the tool taps an element of the scene first. A tool can use that to refuse older references.

In both cases the scene must publish its answers again. A tool that finds the element again is right. A tool that refuses gets `tap-failed`, and one that taps the old place gets `wrong-target`, which is worse because the caller does not know.

A known problem stays in the scene. Add the element to `known` in `scenes.json` with the problem codes and the issue or limit that explains them, `{"sheet-cancel": {"problems": ["missing"], "why": "#187"}}`. Another code on the same element is still an error, and the runner says `FIXED` when a listed code no longer occurs. With `"ref"`, the entry is only for taps with that kind of reference (`TapResult.ref`): `alias` or `id` for sim-use.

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
- `fill(element, text)` is optional and enters a text in a field. Without it, fields get `input-failed`.
- `ref` in the result is optional. It names the kind of reference that the tool used, if it has more than one.
- `ok` is what the tool said. The runner gets the real result from the app.
- The runner times `read` and `tap`. Keep a server or a session open in the object if the tool is used that way, and close it in `close`. `reset` must drop such state, or `read_cold` has no meaning.
- `baseline/sim_use.py` is a complete example. Its option `refs=id` taps `#<id>` instead of `@N`.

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
