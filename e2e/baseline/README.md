# Baseline: how well does a tool read the screen?

The E2E suites in `Tests/` prove that a command works. This directory answers other questions: does `ui` find every element, with the correct name and place, does a tap on that element arrive, and how much work does each step take? Use it before and after a change to the code that reads or touches the screen, or to score another tool on the same screens.

A person runs it for a specific change. It is not part of CI and it does not run on a schedule. The reasons behind the design are in [docs/ai/016](../../docs/ai/016-ui-baseline/000-plan.md).

## Run it

```bash
SIMULATOR_UDID=<UDID> ./scripts/test-runner.sh --build-only    # builds sim-use, installs the Playground
.build/debug/sim-use daemon stop --device <UDID>               # an old daemon would answer for an old build

python3 e2e/baseline/run.py run --device <UDID> --bin .build/debug/sim-use --output /tmp/new.json
python3 e2e/baseline/run.py compare /tmp/old.json /tmp/new.json
```

Use a simulator in English: `type` presses keys, and an input method for another language changes them. On an iOS simulator in another language the runner does not fill fields with an ASCII text, and `compare` ignores their input. For the Safari scene, open Safari once by hand and close its tips.

`run` exits with 1 when an element has a problem that `scenes.json` does not list as known. `compare` exits with 1 when something is worse. It compares the problems and the operations, which do not depend on the load of the machine, so other work can run at the same time. It shows changed times as `time`, but they never count as worse.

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
| `empty-after-tap` | The first read returned no elements, but one later read found the new content in the right place. |
| `missing-after-tap` | The app changed, but the first read lacks the new content at its expected place. |
| `read-failed` | The first read after a tap failed or timed out. The report retains the tap result. |
| `no-transition` | The expected control received the tap, but the app did not publish a new screen. |
| `wrong-text` | The tool reported that it entered the text, but the field has another value. |
| `input-failed` | The tool reported an error, and the field does not have the text. |

Operations: sim-use reports what each command asked the device to do (`SIM_USE_STATS=1`), and a result has them for each command in `counts`, and their mean in the summary.

| Field | Meaning |
| --- | --- |
| `treeReads` | Reads of the whole accessibility tree. |
| `pointReads` | Queries for the element at one point. |
| `otherReads` | Other queries, such as the frame of the app or the keyboard state. |
| `inputEvents` | Input: each touch or key that goes down, moves or comes up on iOS, each action request on Android. |
| `inputSends` | Deliveries of input. One delivery can carry many events. |
| `waitMs` | The fixed pauses that the code asked for, not how long they took. |
| `polls` | Pauses between two checks of a condition. |

`action` is the command itself. `settle` is the wait for the screen after an action, and `settle_ends` in the summary counts why it ended: `settled`, `limit` (still changing at the time limit) or `failed`. A wait polls, and the number of polls depends on the speed of the machine. So `compare` ignores `settle`, and also an `action` with polls, such as a paste with the edit menu. It compares command by command, also the tap and the typing of one `fill`, and adds up the commands that need more and those that need less separately. It ignores a kind of command when the two results have a different number of them. A difference up to 2% is noise: the search on a web page can need one query more for the same screen. The option `--tool-option wait=no` runs the actions with `--no-wait`.

The counts are for measurements, and their fields can change in any release. Not counted: requests that idb makes inside one tree read, `adb` and `simctl` commands, and physical devices. A command that fails has no counts.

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

The runner reads once more only if the first read is empty and the app
confirms the change. It saves `tap.recovery_read` separately. If this read fails
(`tap.recovery_error`) or still lacks the correct content, `missing-after-tap`
remains a new problem. Both `stale-read` and `empty-after-tap` are intermittent.
Repeat across fresh launches and count `tap.read_problem` values, not only
exit codes. One clean run does not establish a fix.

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

For a new iOS scene, subclass `BaselineSceneController` (`Playgrounds/iOS/SimUsePlayground/Baseline/`), call `register` for each element, add the screen `baseline-<scene>` to `BaselineScreen.swift` and add the entry to `scenes.json`. A scene has one state. For another state, such as the same content after a scroll, add another scene that opens in that state.

An entry in `scenes.json` has `id`, `platform`, `screen`, `known` and these optional fields:

| Field | Meaning |
| --- | --- |
| `orientation` | The interface orientation, with the names of `sim-use ios rotate`. The runner turns the device before it opens the scene. Default: `portrait`. |
| `devices` | The beginnings of the simulator types that the scene is for, for example `["iPad"]`. The runner says which scenes it skips. |
| `reopen` | `true` for a scene that a tap closes, such as a menu. Each element then gets a new scene and a new reading, so a tap that misses does not change the result of the next one. |
| `software_keyboard` | `true` for a scene that shows the software keyboard. iOS hides it after a tool typed. The runner then sets `AutomaticMinimizationEnabled` in `com.apple.keyboard.preferences` of the simulator to `false`, and does not set it back. |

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

`events.jsonl` has one line for each touch, `{"id": "plain-8", "time": 1782144000.123}`. `id` is absent when no element received the touch. A line with a `value` is the new text of a field and not a touch. `time` is seconds since 1970 on the clock of the host.

### Web scenes

An entry with `"web": "<file>"` shows that page from `web/`, in Safari (`"screen": "safari"`) or in a web view of the Playground. The runner serves the page. The page reports its own layout, taps and input values. The same page must work everywhere.

Elements take their attributes from `data-id`, `data-role`, `data-expect` and `data-input`. Their rectangles are relative to the viewport. On iOS the runner finds a colored square at the top left of the page in a screenshot to locate that viewport.

For Android, add `--scene android-web-view` for `page.html` or
`--scene android-web-view-icons` for `icons.html` to the command above. Use
an English emulator in portrait with a current WebView. The debug Playground
loads the same page through `adb reverse`. Each launch uses a fresh loopback
server. The runner refuses to replace an existing mapping and removes its own
when it closes the page. The WebView allows only `localhost` and `127.0.0.1`
on that port, so the two frames still have distinct origins. The app writes
its launch ID, screen size and WebView origin from `getLocationOnScreen` to
`files/baseline/web.json`. The runner multiplies CSS coordinates by the page's
`devicePixelRatio` and adds the origin in pixels. It does not use a screenshot.

`data-input` (`input` in the answers) is a text to enter after the taps. Each field gets a new page, because the keyboard of the field before can move the page. The page numbers and sends each new value of the field, and the last one must be equal to the text.

`page.html` has the usual kinds of elements. `icons.html` has 35 small icons with space around them, at places that fit no regular grid. Safari and `WKWebView` do not put their content in the tree that sim-use reads, so sim-use finds it by testing points. WebKit answers with an element near the point, even when the point is on the background. That makes single small elements easy to find and hides how many a search misses, so the page has many.

`long.html` has 1,000 rows with a small icon and a link. Only the rows on the screen are in the answers. It shows whether the cost of a read grows with the length of the page.

`scrolled.html` opens at a scroll position where its smallest link is under the status bar. A hit-test there finds the clock and not the link. `ui` must still list the links that are on the screen.

`banner.html` has a banner over some of its links. WebKit answers a hit-test on an empty part of the banner with the link under it, so sim-use lists a link that a tap cannot reach. These links are known problems.

#### Known Android WebView behavior

The runner still takes the first result of each `ui` command. On Android,
the command itself can poll an empty WebView up to three times. Check
`treeReads` and `polls` for the cost. The text outline now includes hints
for unnamed web fields. The name score still uses `label`. See the
[WebView investigation](../../docs/ai/027-android-webview/000-investigation.md).

Before this change, on an Android 16 emulator with bridge 0.16.2, both text fields
had empty labels in `ui`. The runner found them by position in the warm read.
On each fresh page for a field, the first `ui` returned only the WebView.
The report says `not in this reading`: no tap or text entry was attempted.
`tap.field_found` and `input.field_found` record each fresh read separately.
Only a missing field gives `missing-before-tap` or `missing-before-input`.
Both now count as regressions. The adapter uses `paste` for non-ASCII
input. The host now rejects [Android paste](../../docs/ai/029-android-paste/000-investigation.md)
with `clipboard untouched (paste_unsupported)`. Match the complete phrase
to distinguish an old bridge that could return the same code after a write.
The optional `input_error` string in `scenes.json`
limits the known `input-failed` to messages containing that string. The field
still fails the input check. Other command failures count as new problems.

To reproduce the earlier behavior with the old binary, open a fresh page
with `WebPage.open` on the Android emulator. Wait 0, 1 or 2 seconds before calling `ui` once. In each
case the first read gave one node. On nine more fresh pages the first read
also gave one node. A second `ui` immediately after the first returned 25
nodes in 0 of 3 trials, after 200 ms in 2 of 3, and after 500 ms in 3 of 3.
These are observations, not a wait time to use in the test. The runner does
not retry. Once the fields were available, `type` delivered both test values.
In that earlier run, `paste` changed the clipboard but Android denied the
bridge's verification read. Its old `clipboard_write_failed` error is no
longer a known failure when replayed against the current scene.

### A scene that changes after the reading

`"before_taps"` in `scenes.json` changes the scene between the reading and the tap, so the tap uses a reference that is out of date. Each element gets a new scene and a new reading, because a tool can drop its references at its first tap:

- `"trigger"`: the runner posts a notification and the app changes by itself. The tool cannot know about it. The scene passes the action to `onTrigger`.
- `"tap:<id>"`: the tool taps an element of the scene first. A tool can use that to refuse older references.

In both cases the scene must publish its answers again. A tool that finds the element again is right. A tool that refuses gets `tap-failed`, and one that taps the old place gets `wrong-target`, which is worse because the caller does not know.

A known problem stays in the scene. Add the element to `known` in `scenes.json` with the problem codes and the issue or limit that explains them, `{"sheet-cancel": {"problems": ["missing"], "why": "#187"}}`. Another code on the same element is still an error, and the runner says `FIXED` when a listed code no longer occurs. Add `"runtime": "iOS-26"` when the problem occurs only on the runtimes that begin with it, `"devices": ["iPad"]` when it occurs only on those simulator types, and `"sometimes": true` when it does not occur in every run. With `"ref"`, the entry is only for taps with that kind of reference (`TapResult.ref`): `alias` or `id` for sim-use.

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
- `fill(element, text)` is optional and enters a text in a field. Without it, fields get `input-failed`.
- `ref` in the result is optional. It names the kind of reference that the tool used, if it has more than one.
- `ok` is what the tool said. The runner gets the real result from the app.
- `take_counts()` is optional and returns a list with the operations of each command since its last call, in the form of `stats` in the `--json` of sim-use.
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
