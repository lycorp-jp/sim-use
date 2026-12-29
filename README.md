# sim-use

[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](LICENSE)
[![Tests](https://github.com/lycorp-jp/sim-use/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/lycorp-jp/sim-use/actions/workflows/tests.yml)

Give AI agents the ability to observe and act on iOS Simulator and Android emulator / device screens.

**Observe** — turn any screen into a token-efficient outline an LLM can reason about:

```text
$ sim-use ui
App: Settings  402x874

[Top  y<120]
  @1  StaticText  "Settings"
[Content  y=120..754]
  @5  SearchField  "Search"
  @7  Button  "Sign in to your iPhone"
  @9  Button  "General"
  @10 Button  "Display & Brightness"
  @11 Button  "Wallpaper"
  ...
[Bottom  y>754]
  @43 TabBar
```

**Act** — tap any element by its alias, no coordinates needed:

```text
$ sim-use tap @9
✓ Tap at (201.0, 452.0) completed successfully
```

Plan, code, **verify**, ship — teach this CLI to your agent and close the last gap in the agentic mobile development loop. Let agents verify what they built so you can focus on what matters.

`sim-use` is a cross-platform CLI that drives Apple's Accessibility APIs, the iOS Simulator HID pipeline, and Android's AccessibilityService through a single command surface. It emits a compact, agent-friendly screen description (`ui`) and an alias-cached tap shortcut (`tap @N`) so an LLM loop can observe → act in a few hundred milliseconds per round trip.


- [The observe → act loop](#the-observe--act-loop)
- [Why sim-use](#why-sim-use)
- [Install](#install)
- [Platforms](#platforms)
- [Commands](#commands)
- [Physical iOS devices](#physical-ios-devices)
- [Architecture](#architecture)
- [Viewer](#viewer)
- [Contributing](#contributing)
- [Licence](#licence)


## The observe → act loop

Every interaction follows the same cycle — observe, act, verify:

```bash
sim-use ui                  # 1. read the screen
sim-use tap @9              # 2. act on what you see
sim-use ui                  # 3. verify the result
```

Multiple selector styles for different needs:

| Selector | Example | Best for |
|---|---|---|
| `@N` alias | `tap @9` | Number from the latest `ui`, checked again before pressing |
| `#<id>` | `tap #settingsButton` | Stability — survives layout changes |
| `--label` | `tap --label "General"` | Scripted flows with `--wait-timeout` |
| `-x -y` / `--point` | `tap --point 100,200` | Last resort — no AX data |

On iOS Simulator, `ui` can group the time, network and battery on one
`StatusBar` line. Its `@N` and frame belong to an icon on the right. Tap
that number to scroll to the top in apps that support it. The return
button for the previous app stays separate. Numbers can have gaps.
You can still target individual items by label or ID. Use
`ui --json --no-raw` for their original labels, IDs and frames.

On iOS Simulator and Android, `tap` and `long-press` recheck `@N`, `#N` and
`#N@M` against the current screen. They follow an identifiable control when
it moves. If verification fails, run `sim-use ui` again and choose from
the new outline. Do not retry at the old coordinates. Indistinguishable
controls that trade places without changing the accessibility tree can
still be mistaken for one another.

On the iOS Simulator, they also refuse an `@N` or `#N` when this check shows
that another control is in front of its centre, such as a floating tab bar. The
error names that control. If the control is inside the target, the tap is sent
and a note names it. The check does not find each covered control.

Android `ui` can show a list row's title and summary on one line, for
example `@15 #4  LinearLayout  "Apps" "Assistant, recent apps, default apps"`.
Use `tap @15` for the row or `tap --label "Apps"` for the title. The next
number can skip ahead because the children keep their original numbers.
Both `--json` and `--json --no-raw` show the expanded outline.

On Android, if `ui` shows only a WebView with no children, it reads again
at 200 ms intervals, up to three more times. A blank page can still return
only the WebView. An unnamed web text field can show `hint="Search"`.
Use the field's number or coordinates to tap it. The hint can be a
placeholder, so `--label` does not match it.

A successful full `ui --json` cache write supplies `data.snapshotId`.
Each read gets a new ID. Numbers always use the latest full read on that
device, even if another client made it. Internal checks leave it intact.

Selectors and explicit coordinates work in any orientation — on iOS,
sim-use self-calibrates the current rotation on each command, so `-x/-y` /
`--point` take the numbers `ui` prints. `--coordinate-space native` gives
them in the device's native portrait points instead.


## Why sim-use

- **Token-efficient.** The outline representation is ~16x more compact than a raw JSON accessibility tree. An LLM can read and reason about an entire screen in a few hundred tokens.
- **Nothing hidden.** sim-use walks the full accessibility tree including WebViews, system overlays, and embedded content — no elements are silently skipped. When the frontmost app exposes an empty tree because a remote process owns the visible UI (a system document picker, for example), `ui` automatically retries with cross-process discovery and flags the recovered, flat hierarchy via the `advisory` envelope key.
- **AI-native.** Designed from day one for agent loops, not human testers. Alias-cached taps (`@N`), structured `--json` envelopes with actionable `hint` fields on errors, and a bundled agent skill (`sim-use init --client claude`) that teaches your AI client the full command surface.
- **Fast.** A per-device background daemon amortises init cost across calls. After the first command, each observe-act round trip completes in ~300 ms.
- **Cross-platform.** One command surface drives both iOS Simulator and Android emulator/device. Same verbs, same flags, same `--json` shape — write one agent loop that works on both.


## Install

### Homebrew (recommended)

```bash
brew tap lycorp-jp/tap
brew install lycorp-jp/tap/sim-use
```

On Homebrew 6.0.5+, if you see an "untrusted tap" error, run `brew trust lycorp-jp/tap` first.

Notarized releases keep their upstream Developer ID signature after installation. The ad-hoc signing fallback is only used for legacy, non-notarized release packages.

### Build from source

sim-use is a Swift package targeting **macOS 14+**, built with the latest Xcode toolchain. It links against static XCFrameworks built from [Meta's idb](https://github.com/facebook/idb), which are produced locally by the build script (they are large and not checked into the repository). The idb checkout generates its Xcode project with [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/lycorp-jp/sim-use.git
cd sim-use

# Build the required XCFrameworks (first time only)
./scripts/build.sh dev

# Build sim-use itself
make build
.build/debug/sim-use --help

# Other Makefile targets
make test    # run tests
make clean
```

The XCFrameworks are built without library evolution, so their Swift
modules are locked to the toolchain that produced them — re-run
`./scripts/build.sh dev` after switching Xcode versions.

For release packaging changes, `scripts/verify-brew-install.sh --archive <tarball> --version <version> --require-developer-id` tests the generated formula under a separate name without linking it into PATH. Add `--download-url <release-asset-url>` to test a real Homebrew download against the same archive checksum. The verifier checks that the original binary and Developer ID signature survive installation; it does not replace an existing sim-use installation.

### Xcode 27 (beta)

Xcode 27 betas are fully supported from Beta 4 on (earlier betas ship no
usable `SimulatorKit.framework`), including simulators booted while
Device Hub is open — the HID transport is selected automatically per
boot. Note that Xcode 27 no longer bundles Simulator.app; the one from an
Xcode 26.x install still works, as does Device Hub itself.

**Resize Mode and the iPhone Duo inner display are driven.** Xcode 27 can
put an iOS 27+ simulator into a *resizable app session* (Device Hub's
resize button, or `xcrun devicectl device appResize start`), which moves
the frontmost app onto a virtual `Resizable` display at an arbitrary
size. Xcode 27.1's iPhone Duo has two integrated displays: the cover
display (primary) and the inner display. sim-use reads the displays from
`xcrun devicectl device info
displays` and routes everything to the display that hosts the app: touch
input (`tap`, `long-press`, `swipe`, `touch`, `gesture`, `multi-touch`,
`batch`) goes to that display's digitizer, accessibility hit-tests
(`ui --point`, collapsed-children recovery) run on it, and `screenshot`
captures it. The `ui` header names the Duo screen (`App: Settings  951x669
(landscape-left, inner display)`, `(cover display)`) or Resize Mode
(`display Resizable 560x874`). `ios fold` and `ios rotate` use the same
inner/cover names. An active inner display does not prove a fully open
hinge; half-open states can use it too. These aliases require the Duo
device type and a valid two-panel topology; unknown layouts keep system
names. `--json` keeps raw display names and ids; its `display` object
appears only off the main display. Ordinary single-screen headers stay
unchanged.
On a display other than the main one the orientation comes from
CoreDevice instead of hit-test probes. `record-video` and `stream-video`
(`h264`, `bgra`) capture that display too — the inner panel in its native
portrait orientation, like the main display; a Resize Mode scene cut from
its canvas. A fold during a recording keeps the display it started on and
says so at the end. The screenshot-based `stream-video` formats read the
main display only and refuse there. Explicit `-x/-y` / `--point` coordinates are the numbers `ui`
prints there too; with `--coordinate-space native` they are native to the
display that hosts the app (the inner panel's unrotated points; a Resize
Mode scene's points). `sim-use ios fold closed|open|half|<degrees>` folds and unfolds the
Duo and confirms which display became active; `sim-use ios fold` alone
reports the posture.

An app whose scene is smaller than its display — an iOS 27.0 SDK app keeps
out of the iPhone Duo's status bar strip, an older SDK app runs centred on
the inner display — is placed by a few hit-test probes, so taps land on
it in every orientation.

The display list costs one ~0.1 s `devicectl` query per daemon on a
single-display simulator and at most one every 2 s on a multi-display
one; the Resize Mode check is one `devicectl device info appResize` per
device per 5 s. A `ui` (or a selector tap) whose accessibility root
changed size re-reads both at once — after a fold, or when a session
starts or ends. A raw `-x/-y` tap right after such a change, with no
`ui` in between, can still see the previous answer for that long.
`SIM_USE_DISPLAY_TOPOLOGY_CHECK=0` and `SIM_USE_RESIZE_SESSION_CHECK=0`
turn the checks off (read by the per-device daemon when it starts).
Background: [issue #143](https://github.com/lycorp-jp/sim-use/issues/143),
`docs/ai/009-resizable-app-session/000-investigation.md` and
`docs/ai/010-display-routing/000-plan.md`.

### Linux (Android only)

The Android backend also builds on Linux with a Swift 6 toolchain — iOS
verbs, video capture, the Viewer and `init` are macOS-only. See [docs/ai/008-linux-android-build/linux-guide.md](docs/ai/008-linux-android-build/linux-guide.md) for what is available, how to
build and install, and reaching devices from WSL.

```bash
scripts/install-linux.sh
```

### Agent skill

To install the bundled agent skill into your AI client's skill directory:

```bash
sim-use init                        # auto-detect installed clients
sim-use init --client claude        # non-interactive
sim-use init --client codex         # ~/.codex/skills/sim-use (explicit only)
sim-use init --dest .agents/skills  # project copy, updated manually
sim-use init --print                # print skill content without installing
sim-use init --uninstall --client claude
```

Auto-detection checks only `~/.claude` and `~/.agents`. For a custom Codex
home, use `sim-use init --dest "$CODEX_HOME/skills"` and update it manually.

On macOS, a newer stable release refreshes unchanged copies in
`~/.claude/skills/sim-use` and `~/.agents/skills/sim-use` on the first
ordinary command. It also refreshes unchanged copies installed with
`--client codex`, but does not adopt existing manual copies in `~/.codex`.
The CLI records each installation in
`~/.sim-use/skills.json`. Keep this file and `skills.lock` local to this machine.
It recognizes exact copies from releases v0.9.0 through v0.16.1. Python bytecode
does not count as a local edit. Removing a copy keeps it uninstalled.

The CLI leaves custom destinations, links below the home directory and local
edits alone. An interactive terminal shows a reminder at most once per location
and release. To replace a local copy, review and back up your changes first,
then run `sim-use init --client <client> --force` with `claude`, `agents` or `codex`. Manage linked copies at their source.

Development builds and prereleases skip automatic updates. The CLI never
downgrades a registered copy. Use `sim-use init --print` to inspect the
bundled instructions without changing any files.

## Platforms

sim-use drives both **iOS Simulators** and **Android devices / emulators** through the same command surface. The device ID shape decides which backend handles the call:

  * `1A2B3C4D-...` (UUID) → iOS Simulator
  * `emulator-5554` / `R5CT1ABCD12` / `192.168.1.5:5555` → Android device
  * `00008130-...` (8-16 hex) / 40-hex → physical iPhone/iPad (restricted verb set)

For Android, run `sim-use android init --device <serial>` once to install the bridge APK. See `bridge/README.md` for Android toolchain setup. The bridge first tries device loopback port 8080. If that port is occupied, Android assigns an available port and the CLI discovers it automatically. A running daemon reuses its connection. A new process checks its adb forward and reuses an endpoint that was discovered in the last ten minutes; otherwise it discovers again. Both discover again after a failure or a response that is not from the bridge. Actions with an unknown outcome are reported without being repeated.

If Android is asleep, UI reads and input fail with `device_locked`. Wake the device first. The lock button and diagnostic captures remain available. On an interactive lock screen, `ui` and actions still work. Use `swipe` to dismiss a swipe lock. Ask a person to unlock a device that requires a PIN, pattern or password. sim-use does not unlock it automatically.

A lock screen notice adds `"keyguard":true` to the JSON envelope. `keyguardAt` is `screen` for a screen read or `before_input` for a report from before dispatch (for example, `--no-wait`). A successful swipe can dismiss the lock before the next read. A lock screen can cover the app, so `wait --absent` cannot confirm absence until the lock is gone. After an upgrade, run `sim-use android init --device <serial>` to install the matching bridge.


When `ADB_SERVER_SOCKET` points at an adb server on another machine (`tcp:<host>:<port>`), sim-use reaches the bridge on that host, since that is where `adb forward` listens; `SIM_USE_BRIDGE_HOST` overrides the host.

**Physical iPhones and iPads** (experimental) route through the same top-level verbs — `sim-use ui`, `sim-use tap`, `long-press`, `swipe`, `touch --down --up`, `scroll`, `gesture`, `button home`, `key`, `key-combo`, `key-sequence`, `type`, `paste`, `keyboard-state`, `wait` and `sim-use screenshot` work against a plugged-in device's UDID, in every app. `ui` gives the position of each element, and `tap @N` / `'#<id>'` / `--label` sends a touch to it. The touches need a Mac with Apple silicon and Xcode 27.1 or later. Use `install`, `launch`, `terminate` and `app-state` for apps that Xcode can manage. The remaining verbs reject with the reason and the nearest alternative — never assume capability parity; see the [capability matrix](#physical-ios-devices). sim-use installs and signs no runner.


## Commands

All device-scoped commands accept `--device <ID>` (optional when only one simulator is booted). Three command layers:

  * **Top-level** — cross-platform verbs: `ui`, `tap`, `key`, `key-combo`, `key-sequence`, `scroll`, `long-press`, `swipe`, `touch`, `multi-touch`, `type`, `button`, `gesture`, `keyboard-state`, `wait`, `screenshot`, `record-video`, `stream-video`, `launch`, `terminate`, `install`, `app-state`. Use `paste` on iOS only. Physical iOS devices route through `ui`, `tap`, `long-press`, `swipe`, `touch --down --up`, `scroll`, `gesture`, `button home`, `key`, `key-combo`, `key-sequence`, `type`, `paste`, `keyboard-state`, `wait`, `screenshot`, `install`, `launch`, `terminate` and `app-state` (without `--reset`) only (the rest reject with the reason — see the [capability matrix](#physical-ios-devices)).
  * **`sim-use ios <verb>`** — iOS Simulator commands. `batch`, `rotate` and `fold` are only available here.
  * **`sim-use android <verb>`** — Android-only: `init`, `devices`, `ping`, and the original `android scroll --direction` form.
  * **`sim-use ios-device <verb>`** — physical-iOS-only: `devices`, `ui`, `screenshot`, `tap` (experimental). Peer of `ios`/`android`; also accepts ECIDs and the hierarchy tuning flags the top level doesn't carry.

Run `sim-use --help` or `sim-use <command> --help` for the full flag set.

```bash
sim-use devices
# PLATFORM  KIND       STATE   NAME               UDID                                  RUNTIME
# ios       simulator  Booted  iPhone 17 Pro Max  B34FF305-5EA8-412B-943F-1D0371CA17FF  iOS 27.0
# ios       physical   Booted  My iPhone          00008130-00066D2A10EB8D3A             iOS 26.6
# android   emulator   device  Medium_Phone       emulator-5554                         Android
UDID="B34FF305-5EA8-412B-943F-1D0371CA17FF"
```

One listing covers every target: iOS Simulators (`simctl`), Android devices and emulators (`adb`), and USB-attached physical iPhones/iPads (`FBDeviceControl`). `KIND` — `simulator` / `emulator` / `physical` — is orthogonal to `PLATFORM` and also appears as `kind` in `--json`; capabilities follow the kind (see [Physical iOS devices](#physical-ios-devices) for what physical iOS supports). `--no-physical-ios` skips the FBDeviceControl side entirely (~1 s saved when no device is attached) — the Viewer passes it, since it needs video streaming, which physical iOS does not support.

### Touch & gestures

```bash
sim-use tap @5 --device $UDID                                 # alias from the last `ui`
sim-use tap "#3" --device $UDID                               # 3rd cell of the dominant list ("#2@2": 2nd cell, 2nd list)
sim-use tap "#settingsButton" --device $UDID                  # AXUniqueId
sim-use tap --label "Safari" --device $UDID                   # also: --id, --value
sim-use tap -x 100 -y 200 --device $UDID                      # raw point (or --point 100,200)

sim-use swipe --from 100,300 --to 300,100 --device $UDID      # positional "100,300 300,100" works too
sim-use swipe --from 50,500 --to 350,500 --duration 2.0 --delta 25 --device $UDID

# Low-level touch control
sim-use touch -x 150 -y 250 --down --device $UDID             # then: touch ... --up
sim-use touch -x 150 -y 250 --down --up --delay 1.0 --device $UDID   # long press

# Gesture presets
sim-use gesture swipe-from-left-edge --device $UDID
```

`--pre-delay` / `--post-delay` / `--duration` work on `tap`, `swipe`, and `gesture` alike for coarse timing control.

Edge swipes use visual directions and follow the interface orientation. Explicit `tap`/`swipe`/`touch`/`multi-touch` coordinates, `paste --via-menu --target-x/--target-y` and the pinch/rotate `--center-x/--center-y` are in the same visual space `ui` prints (orientation-calibrated per command; the split `touch --down` / `--up` form calibrates each half). `--coordinate-space native` gives them in the device's native portrait points, as before 0.16.0. Calibration reuses the last `ui` snapshot when it can, so it costs a few milliseconds; with no snapshot it reads the tree once. On Android the flag is accepted and ignored — display coordinates already rotate with the UI.

### Scroll to an element

Use the direction you want to read. `down` shows content below the current view.
Without a target, `scroll` sends one swipe. With a target it checks the first
screen, then each settled screen, and stops as soon as it finds a match.

```sh
sim-use scroll down --device "$UDID"
sim-use scroll down --until "Option 28" --device "$UDID" --json
sim-use scroll up --until-id sheet-row-13 --max-scrolls 4 --device "$UDID"
sim-use scroll right --until "Next" --in 20,180,350,160 --device "$UDID"
```

`--until` takes a literal label. Combine `--until-id`, `--until-label-contains`,
`--until-label-regex`, `--until-value` and `--element-type` as in `wait`. All
conditions apply to the same element. When several lists compete, give
`--in x,y,width,height` in the visual coordinates of `ui` (iOS Simulator
points or Android pixels). Both the swipe and the matched centres stay inside.
When several lists compete, a target that is already visible is found without
`--in`, in any of them.

With one list, a target above or below its rows counts too, such as a link in a
footer or a button on a form. When it is on the first screen, nothing is sent and
the output says `outside the list` (`outsideList` in JSON), because a row that is
not visible yet can have the same name. To find such a row, add `--in` with the
area of the list, or `--element-type`. Bars and tabs do not count.

A page such as Settings › Accessibility mixes links, switches and headings, and
`ui` numbers each kind as its own list. When these lists are in one column,
`scroll` treats them as one area. On a page that is 600 points wide or more, this
is only so when a row of one list is between two rows of another.

On an iOS Simulator page that is 600 points wide or more, such as on an iPad or
an open iPhone Duo, `scroll up` and `scroll down` look for panes side by side.
When only one has a list, a grid or a stack of buttons, it scrolls that one. When more than one can
scroll, it sends nothing, and the error has a ready `--in` for each:

```
Error: scroll_region: The page has 2 parts side by side that can scroll.
Hint: Choose one part: --in 20,0,280,669 (with "General") or --in 340,0,527,669 (with "About").
```

The first line gives the matching `@N`. In JSON, read `data.scrolls` (zero
if already visible) and `data.matches`. To tap a unique match, use its
`aliases.at` number in a separate `sim-use tap @N`. A match means the outline
shows the element. Another view can still block a tap. Verify the result.

On iOS Simulator, a short swipe can open the row under your finger.
If the swipe would end too close to that control, `scroll` tries to extend
it inside the chosen area or start on text. If neither fits, it reports
`scroll_region` without sending that swipe. Check `ui` and give a larger
`--in` inside the list if possible.

On iOS Simulator, an edge match beside a fixed control can trigger one
shorter swipe to bring it into view. It counts against the limit. If the
target still looks covered, the search fails without returning a number.
Android relies on the foreground tree and the selected bounds. On either
platform, use `--in` to exclude browser bars and fixed overlays, especially
on long pages. Dismiss the keyboard if its bounds are unavailable.

The search stops after six swipes or 15 seconds by default (45 seconds on a
physical iPhone or iPad). Override these with
`--max-scrolls` and `--timeout`. The time limit covers the first screen and
all swipes, including the wait for each screen to settle. A read already
in progress can finish late. A late match gets no number. If reads are
slow, allow more time. If the screen keeps changing, wait for it to settle
before searching again.

No movement, the apparent end of a list, a limit or an uncertain result
all exit nonzero with a hint. If a swipe may have been sent, check
`sim-use ui` before acting again.

### Text input

```bash
sim-use type 'Hello World!' --device $UDID
printf '%s' "complex text" | sim-use type --stdin --device $UDID
sim-use type --file input.txt --device $UDID
```

To fill a password, pipe UTF-8 text from its source into `type --stdin`. Keep the password itself out of the shell command. The reader preserves whitespace and rejects invalid UTF-8 before typing. Use `printf '%s'` for text already in a shell variable.

A trailing LF sends Return on iOS and becomes part of the text sent to an Android field. For iOS `type`, convert Windows CRLF line endings to LF before piping the text. The simulated keyboard rejects CRLF before sending any keys.

On iOS Simulators, `type` sends key presses and cannot tell whether a field received them. Run `sim-use ui` first: the field that receives the text has the `focused` tag.

The key presses are those of a hardware keyboard. If the simulator shows its software keyboard, `type`, `ios key-combo` and the `type` and `key-combo` steps of `ios batch` connect the hardware keyboard first (Simulator's I/O > Keyboard > Connect Hardware Keyboard) and leave it connected, so the software keyboard hides. Without that, iOS takes Shift as the on-screen Shift key and capitals and symbols come out wrong. Known limit: on iOS 27.2, some apps can crash because of a UIKit problem when the hardware keyboard connects while the software keyboard is on the screen.

On iOS Simulators, `type` sends one key press per character through whatever keyboard the simulator has active. With an input method that composes text (pinyin, kana), the keys go into the composition and the result is not the text you passed; use `paste` there.

On Android, if `type` reports `No text field has input focus`, find the field's number with `sim-use ui --device "$UDID"`. Run `sim-use tap @N --device "$UDID"` with that number. Confirm that the intended field has focus before repeating the original `type` command with the same input and options.

`sim-use android type --stdin --clear --device "$UDID"` replaces the focused field. An empty stream clears it.

### Paste (IME-safe Unicode)

On Android, `sim-use paste` and `sim-use android paste` return `paste_unsupported` before contacting the bridge. The device clipboard stays untouched. Use `sim-use type --stdin --device <serial>` to append Unicode text, including CJK and emoji, to the focused field. This does not trigger a paste event.

#### iOS Simulator

`sim-use paste` stages UTF-8 text, verifies exact clipboard readback and taps the native Paste action. On iOS, the standard HID Application key opens the focused field's edit menu without moving its caret or selection. This works with Simulator.app and Device Hub, with or without a connected hardware keyboard. It bypasses IME composition and supports CJK, emoji and diacritics without keyboard-layout substitution. Clipboard staging uses verified simctl when CoreDevice ownership is inactive, otherwise verified CoreDevice.

```bash
sim-use paste 'ABC 日本語 🎉' --device $UDID             # at caret
sim-use paste 'new content' --replace --device $UDID   # Select All + Paste

printf '%s' "$CONTENT" | sim-use paste --stdin --device $UDID
sim-use paste --file body.txt --device $UDID
```

Focus the field first for default paste. To choose a field explicitly, use `--via-menu`: it long-presses an id or coordinates before invoking the edit menu. Both forms support `--replace`; neither changes keyboard or clipboard-sync preferences. In a web page, the edit menu opens only with a touch, which moves the caret. So default paste works in an empty web field, and a web field with text needs `--replace` or `--via-menu`, unless its edit menu is already open.

```bash
sim-use paste 'ABC 日本語' --via-menu --target-id chatTextField --device $UDID
sim-use paste 'at xy' --replace --via-menu --target-x 171 --target-y 513 --device $UDID
```

The control must support the native edit menu. `--replace` requires Select All unless the focused control exposes an explicitly empty accessibility value; otherwise it fails before Paste instead of appending. Existing menus require native-menu provenance to distinguish them from app controls. Anonymous modal menus need a verified native dismissal control in the same container; ambiguous or unsupported structures are refused instead of tapping app buttons. Native smart-paste formatting, single-line normalization and paste permission prompts still apply; sim-use does not approve prompts automatically. Verify the resulting field with `sim-use ui`. If completion cannot be confirmed after sending Paste, the command reports an ambiguous result without retrying. Do not paste again if the text is present or you cannot verify the result.

Clipboard sharing can also change the Mac and other devices' clipboards. sim-use holds a host-wide lock for its own paste operations and verifies the clipboard again before Paste, but cannot lock out external apps. Do not run other clipboard writers during a paste. Clipboard mismatch errors never include unexpected contents.

`sim-use ios batch` supports the same default, `--replace`, `--file` and targeted `--via-menu` behavior. A paste step cannot use `--stdin`, which belongs to the batch input.

### What an action prints

`tap`, `long-press`, `swipe`, `gesture`, `button`, `type`, iOS Simulator `paste`, `multi-touch`, `scroll` and `ios batch` wait after the action was sent until the screen stops changing and compare it with your last `ui`. The usual limit is 3 s. On slow screens, `scroll` can wait longer per swipe to allow two reads within its overall timeout. A small change is printed as the lines that differ:

```
✓ Tap at (319.0, 539.0) completed successfully
sent, changed: +1 -1 compared with your last read, settled after 0.67s
+ @32  StaticText  "3"  (229,195 31x57)
- was @12  StaticText  "・"
Your earlier @N still name the same elements; new elements have new numbers.
```

`+` is a new element, `-` one that is gone, `~` one that changed (`~ @32 #2  CheckBox  "Haptic Feedback"  value now "1", unchecked -> selected`). When more than 20 lines changed, the new screen is printed instead, as `ui` prints it:

```
✓ Tap at (201.0, 822.0) completed successfully
sent, changed: +12 -13 ~4 compared with your last read, settled after 2.36s
The screen now:
App: Croc24  402x874

[Top  y<120]
  @1  StaticText  "11:42"  (53,22 42x20)
  @45  StaticText  "Challenge"  (184,74 34x20)
  @7  Button  "Settings"  #gear  (340,66 46x36)
  …
Your earlier @N still name the same elements; new elements have new numbers.
```

A number keeps its meaning until the next `ui`: an element that is still on the screen keeps its `@N`, a new element gets a number above all earlier ones, and the number of an element that went away is not used again. So the numbers of an action are not in reading order, and a number from before the action either names the same element or fails with `No element has @N`. When another app is in front, its screen is printed and every number is new. `#N` is different: it is the place of a row in a list, so after a row came, went or moved it counts the rows of the new screen, and the output says so. Only `ui` numbers the screen from 1 again.

The first line names the outcome:

| First line | Meaning |
| --- | --- |
| `sent, changed` | The screen came to rest and differs from your last read. |
| `sent, no change` | The screen came to rest and equals your last read. This does not prove that the action did nothing: wait for the result with `wait` (see [Waiting](#waiting)). |
| `sent, settled … no earlier read` | The screen came to rest; there was no `ui` to compare it with. |
| `sent, not settled` | The screen was still changing after 3 s. Only the counts are printed: wait for the result with `wait` (see [Waiting](#waiting)), then run `ui`. |
| `sent, result unknown` | The action was sent and reading the screen failed. Read the screen before you send the action again. |

These outcomes alone do not make the command fail: the action was sent. After `type` and `paste`, and after a `batch` that enters text, only the outcome and the counts are printed, so that the text does not come back. With `--json` the same is in `data.settle`. `--no-wait` returns as soon as the action was sent and prints nothing more. `touch` and the keyboard commands (`key`, `key-combo`, `key-sequence`) do not wait.

On iOS Simulator, a tap on a web element in an app can open the address bar instead of activating the element. If the toolbar stays on the side and the address bar expands, `tap` exits 1 with `sent: true` and `settle` in the JSON error. The page can already have acted on the touch. Check the result before tapping again. The check uses the last screen read even if the screen is still changing. It does not apply to coordinate taps, `--no-wait` or batch steps. With `--expect`, the named result decides success instead.

A read of the screen takes some time, and it can list elements of two screens when the screen changes during it. By default, the actions above wait for the screen to settle. If you use `--no-wait` to change pages, wait until an element that only the old page has goes away before you run `ui`. A screen that changes by itself, such as an automatic step to the next page, can give such a read too, and so can an action whose page animation is longer than about 1 s: `sent, changed … settled` can then show both pages. When a result mixes two pages, wait in the same way and read again.

### Confirming the result of a tap

Name the result, and `tap` confirms it in the same command:

```bash
sim-use tap @7 --expect "Order placed" --device $UDID              # this name must appear
sim-use tap --label "Order 1024" --expect-gone "New order" --device $UDID   # this name must go away
```

```
✓ Tap at (201.0, 700.0) completed successfully
confirmed: StaticText "Order placed" appeared after 0.84s
sent, changed: +2 -1 compared with your last read, settled after 1.35s
…
```

`--expect-id` and `--expect-label-contains` are other forms of `--expect`. With `--expect` and `--expect-gone` together, both must hold. `--expect-timeout` defaults to 5 s.

| Result | Exit code | Was the tap sent? |
| --- | --- | --- |
| Confirmed | 0 | Once |
| The result did not come in time | 1 | Once. The output shows what changed instead. |
| The screen could not be read after the tap | 1 | Once. Run `ui` before anything else. |
| The screen already shows the result, or the element that must go away is not there | 1 | No, because such a result proves nothing. |

The tap is never sent a second time. With `--json` the confirmed result is in `data.expect`; a failure has `sent`, and `settle` when the screen was watched after the tap.

One read with the element is enough for `--expect`, so a short message counts. An element of `--expect-gone` must still be gone on the last read. For a page change use `--expect-gone` with a name that only the old page has: elements of the new page can be listed while the old page is still there. Do not use the title of the old page, because it often becomes the back button of the new one.

The options are for `tap`. They cannot be combined with `--no-wait` and are not available in `ios batch` steps.

### Waiting

`wait` reads the screen until a condition holds and sends nothing to the device. Use it instead of `sleep` when the result of an action arrives late.

```bash
sim-use wait --label "Save" --device $UDID            # an element appears
sim-use wait --label "Loading…" --absent --device $UDID   # an element goes away
sim-use wait --stable --device $UDID                  # the screen stops changing
sim-use wait --label "Done" --stable --device $UDID   # appears, then comes to rest
```

Selectors are `--id`, `--label`, `--label-contains`, `--label-regex` and `--value`, narrowed by `--element-type`; they match the names `ui` prints. `--timeout` defaults to 5 s. Stable is about the outline, not the pixels: two reads at least `--quiet` seconds apart (0.5 by default) list the same elements in the same places. An animation that changes no element does not delay it, a value that changes more slowly than `--quiet` does not prevent it, and it cannot know that a change is still to come, so after an action wait for its result first. On success `wait` prints what it found and how long it took; on a timeout it fails and says what the last read showed. It does not renumber the `@N` of your last `ui`; if the screen changed since then, read it again before you use them.

For a result on the same page, wait for the expected label and read the screen:

```bash
sim-use wait --label "Save" --device $UDID && sim-use ui --device $UDID
```

If the action opens another page, wait instead for the old page to go away, not for the new one to appear: elements of the new page can be listed while the old page is still there.

```bash
sim-use wait --label "Only on the old page" --absent --device $UDID && sim-use ui --device $UDID
```

Choose an element that really goes away with the old page. When it is gone, the content of the new page can still be loading. You need this when you change pages with `--no-wait`, when the action reports `no change` because the page opens late, and when the page animation is longer than about 1 s. `--stable` is not enough for a long animation, because the outline can stand still during it.

### Keyboard state

Probe whether the software keyboard is visible. This is useful for keyboard-dependent UI checks; paste does not require branching on this result.

```bash
sim-use keyboard-state --device $UDID        # soft | hidden; non-zero means probe failure
sim-use keyboard-state --json --device $UDID # {"ok":true,"data":{"visible":true, ...}}
```

### Hardware buttons

```bash
sim-use button home --device $UDID
sim-use button lock --duration 2.0 --device $UDID     # long press
sim-use button siri --device $UDID
# Also: side-button. apple-pay requires Indigo; DTUHID does not support it.
```

### Low-level keyboard

Use USB HID keyboard codes on all platforms, also on a [physical iOS device](#keys-on-a-physical-device). For example, 4 is A and 74
moves the caret to Home. Use `button home` for the Home screen. For text,
prefer `type`. A key press goes to the current focus and the input method or
the system can intercept it. Check the effect with `ui` before continuing.

```bash
sim-use key 40 --device "$UDID"                              # Enter
sim-use key 42 --duration 1 --device "$UDID"                 # Hold Backspace
sim-use key-sequence --keycodes 4,5,6 --delay 0.1 --device "$UDID"
sim-use key-combo --modifiers 224 --key 4 --device "$SERIAL" # Ctrl+A on Android
sim-use ios key-combo --modifiers 227 --key 4 --device "$UDID" # Cmd+A on a simulator
```

The existing `sim-use ios` commands still work. On Android you can also
use `sim-use android` or the top-level commands in the Linux build.

- Android 11+ uses adb shell input. Codes 4–49, 51–99, 103 and 224–231
  cover letters, digits, US punctuation, editing and navigation keys,
  F1–F12, keypad keys and modifiers. Unsupported usages stop the entire
  sequence before the first press. Use at most 100 keys. The gap defaults
  to 0.1 seconds (0–5), plus command overhead. Zero sends the list in one call.
- Android 13+ can hold modifiers for `key-combo`. Use distinct modifiers
  from 224–231. Command maps to Meta. Use Ctrl (224) for Android shortcuts
  such as Select All. Android 12 can accept the shell command but omit the
  modifier state.
- Android 15+ accepts `--duration` (0.001–10 seconds, rounded to milliseconds).
  Without this option, `key` sends a short press. If delivery is uncertain,
  inspect the screen. Do not repeat the sequence.

### Batch chaining (iOS-only)

Run multiple steps in a single invocation. Batch reuses one HID session and one AX snapshot across steps, cutting round-trip cost on multi-step flows (Android steps each round-trip through the bridge already, so batching would save nothing there).

```bash
sim-use ios batch --device $UDID \
  --step "tap --id SearchField" \
  --step "type 'hello world'" \
  --step "key 40"

# With element waiting — selector taps poll until the element appears
sim-use ios batch --device $UDID \
  --wait-timeout 5 \
  --step "tap --id LoginButton" \
  --step "tap --id WelcomeMessage"

# From file (one step per line)
sim-use ios batch --device $UDID --file steps.txt
```

Key semantics:

- Exactly one step source per run: `--step`, `--file`, or `--stdin`.
- Fail-fast by default; `--continue-on-error` switches to best-effort.
- A transient boot-readiness failure does not automatically replay the batch. Earlier steps may have completed, including when `--continue-on-error` reports multiple failures. Inspect the UI and completed steps before retrying.
- `--wait-timeout <seconds>` makes selector taps poll for the element to appear — primary mechanism for multi-screen flows.
- A selector tap that reads the screen after an earlier step waits until its target stays at one place for 0.5 s, so it does not tap in the middle of a page transition. A target that keeps moving for 3 s (or `--wait-timeout`, when longer) fails the step.
- `--ax-cache perBatch` (default) reuses one AX snapshot for the whole run; `--ax-cache perStep` refreshes between steps when the UI changes; `--ax-cache none` disables snapshot reuse entirely. `--wait-timeout` polling always refetches.

### Rotation and folding (iOS-only)

`rotate` takes the interface orientation the `ui` header prints and turns
the device until the display that hosts the app shows it, then reads the
result back from CoreDevice. It works on every iOS simulator (iPhone, iPad,
iPhone Duo). An app that does not accept the orientation — a portrait-only
app, SpringBoard on iPhone, `portrait-upside-down` on an iPhone-size screen
— keeps its orientation, and the command reports that with an advisory
(`--json`: `rotate.confirmed: false`) instead of failing.

```bash
sim-use ios rotate landscape-left --device $UDID      # portrait | landscape-left | landscape-right | portrait-upside-down
sim-use ios fold open --device $UDID                  # iPhone Duo: inner display
sim-use ios fold closed --device $UDID                # iPhone Duo: cover display
sim-use ios fold 90 --json --device $UDID             # any hinge angle; reports the display it observed
sim-use ios fold --device $UDID                       # report the posture only
```

Both verbs change the screen geometry, so they clear the cached `ui`
snapshot: run `ui` again before `tap @N`. A fold also wakes a locked device
to its lock screen. Single-display simulators rotate through a GSEvent
sent to SpringBoard; the iPhone Duo rotates and folds through the
vendor-defined HID reports that Device Hub's posture controls send.
Device Hub does not need to be running: the reports go to the simulator's
`dtuhidd`, which starts on demand. The installed CoreSimulator selects
the input transport even when Device Hub is closed. Touches on a secondary
display or in Resize Mode require a DTUHID connection.

### Screenshot

```bash
sim-use screenshot --device $UDID                                 # auto-named
sim-use screenshot --output ~/Desktop/shot.png --device $UDID     # specific file
sim-use screenshot --output ~/Desktop/ --device $UDID             # directory
sim-use screenshot --full-resolution --device $UDID               # every pixel, for small text
```

The output path goes to stdout; progress messages go to stderr.

On an iOS Simulator the image has the size and orientation of the `ui`
coordinates (402x874 for an iPhone 17, 874x402 in landscape), so a point in the
image is a point for `tap --point`. `--full-resolution` keeps each pixel of the
panel, and the image of the main display then stays in portrait also when the
interface is in landscape. On Android the image and `ui` both use pixels. A
physical iPhone or iPad always gives the full image. `--json` has `width`,
`height` and `matchesUI`, which is false when a point in the image is not a
point in `ui`, for example when an iPhone app does not fill an iPad.

### Video streaming & recording

For FFmpeg, use `--format h264` with `-f mpegts`. On both platforms, the
default `mjpeg` stream starts with an HTTP status line and response headers.
`ffmpeg -f mpjpeg` expects only the multipart body, so it cannot read this
stream directly from a pipe or a saved file.

```bash
# Native H.264 live stream (cross-platform) — the fastest path and the one to
# reach for. H.264 in MPEG-TS on both platforms, with no host-side codec pass.
# TS carries PTS, so players pace off the stream and stay in sync indefinitely.
sim-use stream-video --device $UDID --format h264 | \
  ffplay -f mpegts -probesize 32768 -i -

# Muxing the preview to a file works, but it is a live capture, not an
# archive: idle stretches are compressed (see below). For a faithful
# recording use `record-video`.
sim-use stream-video --device $UDID --format h264 | ffmpeg -f mpegts -i - -c copy out.mp4

# Screenshot-backed formats. DEPRECATED on iOS (h264 is ~6x the frame rate at
# an eighth of the bytes) and slated for removal there. Retained on Android:
# `screenrecord` is unavailable on some devices, and this loop is the only way
# to stream from those.
sim-use stream-video --device $UDID --fps 10 --format mjpeg > stream.mjpeg
sim-use stream-video --device $UDID --fps 30 --format ffmpeg | \
  ffmpeg -f image2pipe -framerate 30 -i - -c:v libx264 -preset ultrafast out.mp4

# Record MP4 directly (cross-platform)
sim-use record-video --device $UDID --output recording.mp4            # 30 fps default
sim-use record-video --device $UDID --fps 60 --output smooth.mp4      # up to 60 fps
sim-use record-video --device $UDID --quality 60 --scale 0.5 --output low-bw.mp4

# Record an animated GIF (cross-platform) — auto-plays inline in PRs / issues / chat
sim-use record-video --device $UDID --output demo.gif                 # format inferred from extension
sim-use record-video --device $UDID --format gif                      # sim-use-video-<timestamp>.gif
sim-use record-video --device $UDID --format gif --fps 15 --scale 0.4 --output demo.gif
```

On iOS, `record-video` and `stream-video --format h264` share one set of
H.264 encoder settings (`--fps`, `--quality`, `--scale`, keyframe interval)
through a single factory, so the two verbs cannot drift apart on how the
picture is encoded. They do differ downstream: recording takes Annex B through
the host-side muxer into an MP4, while streaming takes MPEG-TS straight to
stdout. `h264` streams at a constant `--fps` (default 30, which is also the
streaming cap); measured on a booted iPhone 17 Pro it runs ~220 KB/s at
30 fps where `mjpeg` manages ~4 fps at ~1.9 MB/s.

`stream-video` is a *preview*: its timeline advances by the real gap between
pictures but never by more than 0.2 s, so an idle screen does not leave a hole
a player has to sit through before it reaches the next picture. That is the
right trade when the question is "what is on screen now", and it means the
stream is not a faithful record of elapsed time — piping it to a file turns a
60-second pause into 0.2 seconds of output. `record-video` keeps real arrival
times and is what to use for an archive. Ctrl-C ends a stream, and so does
quitting the player: a closed pipe is an orderly stop on both platforms.

`-probesize 32768` is not decoration. ffplay identifies the stream by reading
a bounded amount of it, and the default budget is measured in seconds of
*media*. Android's capture is variable-frame-rate: while the screen is still,
`screenrecord` emits no pictures at all and the stream thins to just its
program tables (a few KB/s), so a media-time budget can take arbitrarily long
in wall-clock terms to fill. Bounding the probe by bytes instead lets it
return after a picture or two. Two things do not help: `-analyzeduration 0`
(zero selects ffmpeg's default window rather than disabling it, and the open
measured identically with and without it) and `-fflags nobuffer` (it starves
the probe of the data it needs and ffplay never opens the stream). One
consequence to know about: a still Android screen sends no pictures, so the
window appears only once something on the device moves. iOS streams at a
constant rate and opens at once.

Both platforms carry `h264` in MPEG-TS, and the reason is worth knowing: a
bare H.264 elementary stream has no timestamps at all, so a player has to
guess the frame rate — ffprobe reads such a stream as 25 fps whatever it
really is — and when the guess is under the real rate the picture falls
further behind the device every second, without bound. MPEG-TS carries a PTS
per picture on a 90 kHz clock, so the player paces off the stream instead.
iOS gets TS straight from the simulator's encoder; on Android, `screenrecord`
only emits Annex B, so sim-use re-containers it host-side (no re-encoding —
the frames pass through untouched, only the wrapper is added). Frame rate
differs by platform: iOS honours `--fps` as a constant rate, Android runs at
the device's native variable rate.

`record-video` captures a real H.264 stream and muxes it straight into the
MP4 (passthrough — no per-frame screenshot re-encoding). iOS records at a
constant `--fps` (default 30, max 60); Android records at the device's
native variable frame rate (`--fps` ignored, `--quality` → bitrate,
`--scale` → size) and stitches across the `screenrecord` per-invocation
limit on API < 34 automatically. Rotating the display mid-recording stops
capture on Android (an MP4 track can't change frame size). Press Ctrl+C to
stop; sim-use finalises the MP4 before exiting.

`--format gif` (or a `.gif` `--output` extension) records the same H.264
stream to an intermediate MP4, then transcodes it into a looping GIF once
recording stops — sampling at `--fps` (GIF default 10, capped at 50 by the
format's centisecond delay floor) and scaling at `--scale` (GIF default
0.5), since full-rate full-scale GIFs get enormous. Per-frame delays
follow the source timestamps, so Android's variable frame rate stays true
to wall-clock. If the transcode fails, the intermediate MP4 is preserved
and its path reported, so the footage is never lost. GIF is meant for
short clips: the encoder holds every frame in memory until the file is
written, so for sessions beyond a few hundred frames prefer a lower
`--fps` or `--format mp4`. Because the GIF loops forever, `--gif-markers`
can bracket the clip with START/END marker cards (~1 s each) so the
boundary is visible.

### Accessibility inspection

```bash
sim-use ui --device $UDID                      # compact outline (default)
sim-use ui --json --device $UDID               # structured envelope
sim-use ui --json --no-raw --device $UDID      # envelope without the raw tree (much smaller)
sim-use ui --point 100,200 --device $UDID      # specific point (same UI space as outline frames)
sim-use ui --deep-read on --device $UDID       # also the elements that apps give only to test clients
```

The `--json` envelope carries the raw accessibility tree under `data.raw` by default; `--no-raw` drops it while keeping `outline` / `entries` / `lists` intact — prefer it in agent loops where the raw tree is only debugging ballast.

With `--json`, a failure is one line on stdout too: `{"ok":false,"error":"…","hint":"…"}`. When the command line itself is wrong, such as an unknown flag or two targets, the envelope also has `"usage":true`, `hint` has the usage text, and the exit code is 64: nothing ran, so correct the command and do not retry it as it is. stderr has the same text as without `--json`.

**Deep read (iOS simulator).** An app gives a test client more elements than it gives other clients: places on a map, segments, links in a text, parts of a date picker. `ui` reads that deeper tree too when the screen shows a sign of such elements, adds those that a hit-test finds on the screen, and prints a line such as `Deep read: tab; 5 elements confirmed`. This takes some hundred milliseconds more. `--deep-read on` reads it on each screen, for when you can see a control that `ui` does not list; `--deep-read off` never reads it. `wait`, `tap` and `ios batch` have the same option and use the value of your last `ui` by default. With `--json` the details are in `data.deepRead`. If the screen changes during the read (`screen_changed`), no deep elements are added. Wait for the transition to finish and run `sim-use ui --device "$UDID"` before using a number.

**Web pages (iOS simulator).** Another process owns the elements of a web page, so `ui` finds them with hit-tests, and then adds the small controls that these missed from a list that iOS keeps. A missed text can still be absent. `--max-probes 0` turns off both.

**Panels (iOS simulator).** `ui` does not list an element that a panel cuts off or that is behind another control, such as a row behind a floating tab bar, because a tap on it arrives at something else. A note gives the number of these elements; scroll the panel to show them. A tap by label or id on such an element is refused and says so. On a screen with a web page this check does not run. `--max-probes 0` turns it off.

**More content.** When a list or page has content below the screen, the last line is ``More below: `sim-use scroll down`.`` On Android it adds `--in x,y,width,height` when more than one area can scroll. `--json` has `data.moreBelow: true`. No such line is not proof of the end: `ui` says nothing when the app gives no reliable sign, for example in a grid on Android, or for a native list when the Android bridge on the device is from an older version. On an iOS Simulator, web pages, the home screen and screens with an alert or a keyboard never have the line. Physical iOS devices do not have it.

The outline uses region banding (`[Top]` / `[Content]` / `[Bottom]` / declared `Group` regions; on an iPhone Duo, `[Trailing  x>=N]` / `[Leading  x<=N]` for the vertical bar of an iOS 27.1 SDK app) and `@N` / `#N` / `#N@M` / `#<id>` alias addressing. When the device is rotated, the `App:` header carries an orientation tag (e.g. `(landscape-right)`) and the `--json` envelope an `orientation` field.

A list cluster detector runs on every snapshot and attaches `#N` aliases to detected list cells — outline lines render as `@N #M` (dominant list) or `@N #M@S` (scope `S>1`). The `--json` envelope adds a `lists` array (one summary per cluster, ordered by detector score, dominant first) and per-cell membership under `entries[*].aliases.list`.

### Apps: install, launch, terminate

```bash
sim-use install build/MyApp.app --device $UDID                 # .apk on Android
sim-use launch com.example.app --device $UDID                  # comes to the front if it is running
sim-use launch com.example.app --restart --device $UDID        # always a new process
sim-use launch com.example.app --device $UDID -- -SkipOnboarding YES   # app arguments, iOS only
sim-use terminate com.example.app --device $UDID
```

`launch` waits until the screen stops changing (up to 3 s) and prints it with `@N` numbers when available. `--no-wait` skips this read. On a physical device, a web page, a screen that is still changing or an unavailable screen reader can leave the result without numbers. Check the result and run `sim-use ui` if you need a new read. `launch` fails if it detects that the process exited during the wait. It does not launch the app again. A running app cannot get new arguments, so `launch … -- <arguments>` then needs `--restart`.

On a **physical iPhone or iPad**, use an unlocked device connected by cable. `install` takes a `.app` built and signed for that device, not a simulator build or an `.ipa`. Xcode's `devicectl` decides which apps you can start or stop. If the result is uncertain, check the device before you repeat a command. On iPad, an app can ignore touches after a quick restart. If a tap has no effect, run `sim-use button home`, then `sim-use launch <bundle-id>` without `--restart`. Check the screen before you retry the tap.

On simulators and Android, unlike `simctl` and `adb`, these commands tell the crash detection which app they stopped, so the next command prints no `PROCESS DISAPPEARED` for it. Crashes of this app after the launch, and of other apps, are still reported. `install` keeps the data of an installed version. To remove an app or its data, use `simctl` or `adb`.

### App state & crash detection

```bash
sim-use app-state --device $UDID                              # list running apps
sim-use app-state --bundle-id com.example.app --device $UDID  # running | not_running
sim-use app-state --reset --device $UDID                      # re-baseline crash detection
```

On a physical iPhone or iPad, `app-state` lists running apps, not extensions or system services. `--bundle-id` adds the state of one app to the list. There is no crash detection between commands, so `--reset` is not available.

While the daemon drives a device, it watches for the target process disappearing between commands and surfaces a banner on the next `ui` call. The signal is process liveness (not foreground identity), so backgrounding for a permission dialog or share sheet never false-fires. On Android, `ui` also detects the AOSP system crash dialog directly from the accessibility tree. Call `app-state --reset` after you stopped or launched an app with another tool; `SIM_USE_NO_CRASH_DETECT=1` disables detection entirely.

### Daemon

UDID-scoped commands auto-spawn a per-UDID background daemon on first use and reuse it on subsequent calls, amortising FBSimulatorControl / accessibility init (~200 ms per `ui`-shaped call). Scripts do not need to manage the daemon.

```bash
sim-use daemon status
sim-use daemon stop --device $UDID
sim-use daemon stop --all

# Force in-process execution for a single call (diagnostics)
SIM_USE_NO_DAEMON=1 sim-use ui --device $UDID
```

With `SIM_USE_NO_DAEMON=1`, every command runs in-process. For iOS Simulator
input, sim-use now waits for the DTUHID service to answer before it sends
input on that transport. It can start the service even when Device Hub is
closed. If the connection fails, the command fails instead of trying a
different transport. A successful send is not an acknowledgment from the
app. Check `ui` before repeating an action whose result is unclear.

Daemons self-exit after 600 s of idle and log to `/tmp/sim-use-<uid>/<UDID>.log`. Streaming commands (`screenshot`, `record-video`, `stream-video`) always run in-process regardless.


## Physical iOS devices

> **Experimental:** its commands and compatibility may change while the device matrix grows.

A connected iPhone or iPad must be paired, trusted, unlocked and in Developer Mode. sim-use installs no XCUITest runner and performs no signing. `ui`, `screenshot` and input at a point work with every app, system apps included; see [Positions in `ui`](#positions-in-ui) and [Input at a point](#input-at-a-point).

The older channel, which `sim-use ios-device` always uses and the top-level verbs only when the positions are not available, has one more condition: the foreground app must be signed with a Development provisioning profile whose final code-sign entitlements contain `get-task-allow=true`. A Release-configuration build remains supported when installed with a Development profile. In Distribution/Ad Hoc, TestFlight, App Store and system apps, that channel fails with an entitlement-oriented diagnostic.

Verify the app before installing it when in doubt:

```bash
codesign -d --entitlements :- /path/to/MyApp.app
# ... <key>get-task-allow</key><true/> ...
```

The top-level verbs route a physical UDID automatically — the same observe → act → verify loop as every other target:

```bash
sim-use devices                      # physical devices appear with kind `physical`
# ios  physical  Booted  My iPhone  00008140-000210603A40801C  iOS 27.0
UDID="00008140-000210603A40801C"

sim-use ui --device $UDID
# The same outline as for a simulator, with the position of each element
sim-use ui --point 200,400 --device $UDID

sim-use tap @5 --device $UDID
# ✓ Tap at (196.5, 412.0) completed successfully
# sent, changed: +3 -1 compared with your last read, settled after 1.52s
# …
sim-use tap --label "Friends" --element-type Button --device $UDID

# Dynamic labels can use the regular substring selector vocabulary.
sim-use tap --label-contains "Reply" --element-type Button --device $UDID

# Or target the stable accessibility identifier shown as #id.
sim-use tap '#BackButton' --device $UDID

# Screenshot — any screen, not limited to development-signed apps. Prints the
# absolute saved path on stdout (plus a confirmation on stderr).
sim-use screenshot --device $UDID
# /Users/me/Device Screenshot - My iPhone - 2026-08-27 at 09.34.10.png

# --json everywhere, shared {ok, data} envelope.
sim-use tap '#BackButton' --json --device $UDID
# {"ok":true,"data":{"identifier":"BackButton","kind":"physical","label":"sim-use Playground","role":"Button","x":38,"y":84}}
```

The `sim-use ios-device` namespace remains as the physical-only peer of `ios`/`android` — same three verbs plus `devices`, and additionally accepts ECIDs (shape-based routing can't recognise a bare ECID) and hierarchy tuning flags (`--fast`, `--concurrency`, `--connections`).

A device is addressed by UDID or ECID, and `--device` is optional only when exactly one is attached (top-level auto-resolution still picks booted simulators only). A freshly attached device may be listed by ECID until a session has opened (AMDevice publishes the lockdown UDID lazily). Look at the result of every action: a successful tap means that the touch was sent, not that the app did what you want.

### Positions in `ui`

`sim-use ui` gives the same outline and the same `--json` as on a simulator: points of the screen in its present orientation, which `tap --point`, `long-press` and `swipe` accept directly. A read takes about 1 s; a web page with hundreds of elements takes longer. The device must be connected by cable. When the reported orientation is not certain, which can occur on an iPad after fast turns, `orientation` is left out of the JSON; the positions stay right. The positions were compared with those in an app on iOS 26 and 27.

  * **When the positions cannot be read**, for example on another version of iOS, `ui` uses the older audit channel. The output then says so and gives the reason (advisory `device_positions_unavailable`; in `--json` also `data.deviceRead`). That read has no positions, takes several seconds and needs a development-signed app. `--point` fails. Set `SIM_USE_DEVICE_READ=frames` to try the positions on another version of iOS.
  * **"The accessibility service of the device did not answer"** (`code` `device_service_stuck`): the service waits for an app that iOS suspended, usually the one that was in front before. Open that app for 10 seconds, and the service goes on. Then open the app that you want again, and look at its `ui` before you repeat an action: the other app can have an element with the same name. If this does not help, stop the service `axauditd`: `xcrun devicectl device info processes --device <id>` gives its process, and `xcrun devicectl device process signal --signal SIGKILL --pid <pid> --device <id>` stops it. It starts again with the next command. sim-use does not do this on its own. An action that fails with this error sent nothing. An action that needs no read before its input, such as `tap --point` or `button home`, is sent, and only its result is not known.
  * **"The app in front gives no elements"** (`code` `nothing_to_read`): this occurs on the Home Screen of an iPad when the App Library is in the Dock, and for a page that still loads. Wait and read again, or use a screenshot and `tap --point`.
  * **`data.deviceRead.reconnected: true`** in `--json`: the device closed the first connection before it answered, and the read connected one more time.
  * **The keyboard of a turned iPad:** iPadOS reports the keys in the axes of the screen in portrait. `ui` corrects this, also for the keyboard of an app and for a floating keyboard. For text, `type` stays the better way.
  * **Web pages on iOS 27.2.1:** after a scroll, the device reports the elements of a web page 0.7 to 1.5 points too low. `ui` lists the positions as the device reports them and does not correct them. This did not occur on iPadOS 26.7.4.
  * **Web pages:** when a web view does not start at the top left corner of the screen, iOS lists the wrong part of the page. `ui` corrects this. In `--json`, `data.deviceRead.webPage` then has the numbers of `added` and `removed` elements. The advisory `web_page_incomplete` (`isComplete: false`) means that some visible elements can be missing.

### Tap on an element

`sim-use tap @N`, `'#N'`, `'#<id>'`, `--label`, `--label-contains`, `--label-regex` and `--value`, with `--element-type` and `--frame`, select the element as on a simulator, also with `--duration`, `--wait-timeout` and the [`--expect` options](#confirming-the-result-of-a-tap). `long-press` takes the same targets. The command reads the screen, asks the device which element is at the touch point, and sends the touch. It has the requirements of [input at a point](#input-at-a-point).

  * **`@N` names an element of the last `ui`, not a place.** When the element is still at its place, one question to the device is enough, so this form is the fastest. When it moved, the touch follows it. When it is gone, has another name, or the app started again, nothing is sent.

  * **When another element is at the point**, for example a bar above the target, nothing is sent and the command fails with the `code` `target_not_at_point` and the name of that element. A cover that accessibility does not know, such as a plain dimmed view or the area around a floating bar, cannot be noticed: the touch goes to the cover. For a button in a search bar, the device can name only the bar. The touch is sent, and the advisory `outer_control_at_point` says so.
  * **When the positions or the input are not available**, for example on an Intel Mac or on a version of iOS that was not verified, the element gets the accessibility action *Activate* and not a touch. The output then says so and gives the reason (advisory `activated_without_touch`). That action needs a development-signed app, and finds an element only by `#<id>`, `--label` or `--label-contains`. `sim-use ios-device tap` always uses it. `@N`, `--duration`, `--wait-timeout` and `--expect` need the positions, so they fail there. When the device fails during the read, for example because its connection closes, the command fails and sends nothing.

### After an action

`tap`, `long-press`, `swipe`, `gesture` and `button home` wait until the screen stops changing and print what differs from your last `ui`, as on a simulator. New elements get numbers that you can use at once. `--no-wait` returns as soon as the input was sent.

  * **The wait has a limit of 3 s**, also for a read that has started. After it the command succeeds and says that the screen is not known to be settled. This is usual for a very long web page, whose reads take some seconds each: use `--no-wait` there.
  * **On a web page** the command only tells that the screen came to rest. A complete read can take more than 10 s for a long page, so the changes are not compared and the numbers stay those of your last `ui`: run `ui` again. In `--json`, `data.settle.incompleteWebPage` is `true`. With an `--expect` option the reads are complete, and the changes are given.
  * **`sim-use wait`** reads the screen until an element is there, is gone, or the screen is stable. A read that has started before the timeout is finished, so the command can take a few seconds more. When elements of a web page are missing in the read, an element does not count as gone.

### Scroll and gestures

`scroll` works as on a simulator, with the same targets: see [Scroll to an element](#scroll-to-an-element). The number that it prints for a target can be used at once.

  * **One scroll takes about 4.5 s**, because the screen is read until it rests. A search stops after six scrolls or 45 s, and the error says how many scrolls were sent: give `--max-scrolls` and `--timeout` for a longer list. A read also ends at this time. A web page with hundreds of elements needs still more time for each scroll, so prefer `swipe --no-wait` and a screenshot there.

`gesture` has the `scroll-*`, `pinch-*` and edge presets, less than 5 s long, with `--center-x`, `--center-y`, `--radius` and `--scale` for a pinch. The two fingers of a pinch are side by side. Not available: `rotate-*`, `--steps`, `--step-ms` and `--coordinate-space native`.

```bash
sim-use scroll down --until "Privacy & Security" --device $UDID
sim-use gesture pinch-out --center-x 400 --center-y 500 --device $UDID
sim-use gesture swipe-from-left-edge --device $UDID     # back
```

### Input at a point

```bash
sim-use tap --point 200,400 --device $UDID          # or -x 200 -y 400
sim-use tap --point 200,400 --duration 2 --device $UDID
sim-use long-press --point 200,400 --device $UDID
sim-use swipe --from 100,600 --to 260,300 --duration 0.6 --device $UDID
sim-use touch -x 200 -y 400 --down --up --delay 1.5 --device $UDID
sim-use button home --device $UDID
```

These work in every app and on the Home Screen. They need:

  * a Mac with Apple silicon and macOS 26.6 or later,
  * Xcode 27.1 or later, started once on this Mac. It does not need to be the selected Xcode,
  * a cable to the device, which must be unlocked, trusted and in Developer Mode.

Coordinates are **points** of the screen in its present orientation, with the origin at the top left. A screenshot of a physical device has pixels, so **divide its coordinates by the scale of the screen**: 2 on an iPad, 3 on most iPhones. For example, pixel (1200, 900) of an iPhone screenshot is point (400, 300). A point outside the screen is refused, and the hint has the scale.

A tap takes about 2 s. An input must be shorter than 5 s. The position was measured on iOS 26 and 27; on other versions the command works but gives a warning.

`touch` needs `--down` and `--up` in one command, as on Android, and `--delay` must be shorter than 5 s (10 s on a simulator). An input is sent as a whole, so a touch cannot stay down between two commands.

The first input starts a helper process for the device. It stays for the next inputs, and ends after 10 minutes without one. `sim-use daemon status` and `sim-use daemon stop` include it. With `SIM_USE_NO_DAEMON=1` each input has a helper of its own.

The helper stays because the input service of the device (`dtuhidd`) gets slower with each process that connects to it. After some hundreds it loses short taps, although the command succeeds. From the 150th connection, each command gives the advisory `input_service_worn`, with the command that restarts the service. The service starts again with the next input. sim-use does not restart it itself, because that interrupts other programs that use it, such as Device Hub.

If a check fails before the first input, the command sends no keys or touches. With `--json`, `code` has the reason:

| `code` | Meaning |
|---|---|
| `device_locked` | The device is locked. |
| `device_not_wired` | The device is not connected by cable. |
| `stale_orientation` | The device reports an orientation of its screen that does not agree with the device or with the app in front. This can occur on an iPad after a turn by 180 degrees, or after fast turns. The input could go to a wrong point. The `hint` says how to recover. |
| `point_off_screen` | A point is outside the screen. |
| `target_not_at_point` | A different element is at the touch point of the element. |
| `web_page_incomplete` | Not all elements of a web page could be checked, so `tap` on an element could choose the wrong one of two with the same name. Tap again, or use `tap --point`. |
| `target_changed` | The element that `--value` selected got a different value before the touch. |
| `device_unreadable`, `input_failed` | The device did not answer, or refused the input. |
| `device_service_stuck` | The accessibility service of the device did not answer. The `hint` says how to recover. |
| `unsupported_host`, `helper_missing`, `version_mismatch` | This Mac or this installation of sim-use cannot send input. |
| `outcome_unknown` | The input was possibly sent. Look at the screen before you send it again. |

### Text on a physical device

Tap the field first. The app must have **one enabled, focused text entry**. `ui` does not always list it: some apps hide the field in another element, such as a search bar. Fields in web pages work too. Keep the app and focus unchanged until the command ends. Do not run other input commands at the same time.

```bash
sim-use type 'Hello123!' --device "$UDID"
printf '%s' 'こんにちは 🌱' | sim-use paste --stdin --device "$UDID"
sim-use keyboard-state --device "$UDID"  # soft or hidden
```

* `type` accepts up to 1024 printable US ASCII characters. Each sequence holds 62 characters, with a character that needs Shift counting twice. The command validates the whole input first. If a sequence fails, it stops, checks how much arrived if possible and exits with an error. It never switches the device keyboard. Some non-English keyboards, such as Pinyin, insert spaces in the text. Switch to an English keyboard on the device or use `paste`.
* `paste` writes UTF-8 text to the **device clipboard** and sends Command-V once. The clipboard can sync to your Mac and other devices. The old content is not restored, even on failure. Use the `devicectl` of Xcode 27 with pasteboard support. There is no `--replace`, menu or explicit target on a device. Both commands accept an argument, `--file` or `--stdin`.
* If `paste_permission` reports a prompt, **Command-V has already been sent**. Check the prompt with `ui`. If you intend to allow it, `tap` the Allow Paste button, then read the field. Do not repeat `paste`.
* `keyboard-state` detects software keys. Device Hub can hide them even when a field has focus.

By default, the command reads the field again. With `--json`, `data.verification` is `matched` only for a complete insertion. A selection replacement or an app that formats its value can prevent an exact comparison. `text_focus` means no keys were sent. For `text_mismatch` or `outcome_unknown`, inspect the field before any further input. Do not assume that a failure means nothing arrived.

`secure` (password), `unreadable_web` (missing value before or after input), `timeout` (the second read took over 5 seconds) and `skipped` (`--no-wait`) mean **sent, not verified**. They exit with success. Check the result yourself, including any paste prompt. The output does not include the text.

### Keys on a physical device

`key`, `key-combo` and `key-sequence` take the same HID codes as on a simulator. They need what [input at a point](#input-at-a-point) needs, and go to the present focus.

```bash
sim-use key 40 --device "$UDID"                                # Enter
sim-use key-combo --modifiers 227 --key 4 --device "$UDID"     # Cmd+A
sim-use key-sequence --keycodes 43,43,40 --device "$UDID"      # Tab, Tab, Enter
```

* `key --duration` must be shorter than 5 s (10 s on a simulator).
* One input takes at most 256 events and less than 5 s, so a long `key-sequence` is sent in parts, for example 42 keys at a time with the usual delay. Between two parts the delay is more than 1 s longer than `--delay`. If a later part fails, the command stops with `outcome_unknown` and says how many keys were sent. Do not send the sequence again.
* The codes are 4–164, 176–221 and 224–231. One other code stops the command before the first key.
* The commands do not read the screen. An input method, for example Pinyin, gets the letters as from a hardware keyboard. For text, use `type`, which checks the result.

### Capability matrix

**Never assume capability parity with the simulator.** Only the verbs with ✅ route; everything else fails with the reason and the nearest alternative (as a `hint` in `--json`):

| Verb | Simulator | Android | Physical iOS |
|---|---|---|---|
| `ui` / `describe-ui`, also with `--point` | ✅ | ✅ | ✅ any app, with positions |
| `tap` and `long-press` on an element, by `@N`, `#N`, `#<id>`, label, value, type or `--frame` | ✅ | ✅ | ✅ any app |
| `tap --wait-timeout`, `--expect` and its other forms | ✅ | ✅ | ✅ |
| `tap -x/-y/--point`, also with `--duration` | ✅ | ✅ | ✅ less than 5 s |
| `long-press`, `swipe` | ✅ | ✅ | ✅ less than 5 s |
| `button` | ✅ | ✅ | ✅ `home` only |
| `screenshot` | ✅ | ✅ | ✅ any screen (CoreDevice) |
| `scroll` | ✅ | ✅ | ✅ any app |
| `gesture` | ✅ | ✅ | ✅ `pinch-*`, `scroll-*` and the edge swipes, less than 5 s. ❌ `rotate-*` |
| `touch` | ✅ | ✅ `--down --up` in one command | ✅ `--down --up` in one command, less than 5 s |
| `multi-touch` | ✅ | ✅ | ❌ use `swipe` or `gesture` |
| `type` | ✅ | ✅ | ✅ printable US ASCII |
| `paste` | ✅ | ❌ use `type` for Unicode | ✅ focused field only |
| `wait` | ✅ | ✅ | ✅ any app |
| `keyboard-state` | ✅ | ✅ | ✅ |
| `record-video`, `stream-video` | ✅ | ✅ | ❌ use `screenshot` |
| `key`, `key-sequence` | ✅ | ✅ Android 11+, timed holds on 15+ | ✅ a hold of less than 5 s |
| `key-combo` | ✅ | ✅ Android 13+ | ✅ |
| `ios batch` | ✅ | ❌ | ❌ |
| `launch`, `terminate`, `install` | ✅ | ✅ no launch arguments | ✅ signed device `.app` for `install` |
| `app-state` | ✅ | ✅ | ✅ except `--reset` |

Pass a physical UDID to a `sim-use ios <verb>` (simulator-only by contract) and it fails fast with a pointer back to the routed verbs.

This channel deliberately differs from the simulator backend:

  * **No silent difference.** The verbs that are not supported reject a physical UDID with the reason and the nearest alternative.
  * **The device does not name the app in front.** sim-use compares its process instead, so the numbers of the last `ui` end when the app starts again, and `appPackage` is empty.
  * **Screenshots go over CoreDevice, not the audit daemon.** `screenshot` shells out to `xcrun devicectl device capture screenshot`, a separate channel with different rules: it is not limited to development-signed foreground apps and captures whatever is on screen, SpringBoard and system apps included. Screen *recording* exists on the same channel (`devicectl device capture screen-record`) but is capability-gated per device (CoreDevice can report "Screen Recording is not supported by this device") and is not exposed yet.
  * **No recording yet.** Screen recording is not exposed (see the CoreDevice capability gate above). `--json` *is* supported on every `ios-device` verb, with the same `{ok, data}` envelope as the rest of the CLI: `devices` returns unified device rows (the `deviceId` / `kind` / `runtime` schema of top-level `sim-use devices --json`), `ui` returns the outline text plus structured rows (`depth` / `role` / `label` / `#identifier`) with element/node counts and timing, `tap` returns the matched element, and `screenshot` returns the saved path. Errors carry a machine-readable `hint` alongside the message.
  * **`sim-use ios-device ui` is the older read.** It uses the audit daemon: no positions, development-signed apps only, and a few seconds for a full tree. `--fast` stops at labelled elements and is roughly 40% quicker, at the cost of about a quarter of the elements. Its outline follows accessibility nesting and reading order. Use `sim-use ui`.


## Architecture

sim-use drives iOS Simulators through the lower-level XCFrameworks of Facebook's [idb](https://github.com/facebook/idb) (statically linked), Apple's Accessibility APIs, and the simulator HID pipeline. Android devices are driven through an on-device bridge APK that exposes the AccessibilityService tree and input injection over HTTP, tunnelled via `adb forward`. Physical iOS devices go through a third path: idb's `FBDeviceControl` opens a lockdown service connection, over which sim-use speaks Apple's DTX message protocol to the accessibility audit daemon (screen capture instead shells out to Xcode's `devicectl`). Input at a point on a physical device goes through `sim-use-device-input`, a small program that is installed beside `sim-use` and uses idb's `FBDeviceHID`. Every surface — simulator, Android and physical iOS — supports `--json` with the shared `{ok, data}` envelope.


## Viewer

A local web app that renders `sim-use ui --json` onto a scaled SVG canvas — see which elements the accessibility tree exposes, spot blind spots, and tap directly from the browser.

```bash
sim-use viewer
```

No Node or npm needed — the SPA is bundled into the binary. Opens your browser automatically. For front-end development on the Viewer itself, see [`Tools/Viewer/README.md`](Tools/Viewer/README.md).


## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md) for development setup, coding conventions, and the DCO sign-off every contribution needs.

`make e2e-device` runs the input tests on a connected iPhone or iPad. `ARGS=--manual` adds the tests that need a person (lock, turn, unplug). Neither restarts the device. Only `ARGS=--restart` does: it runs on an iPad only, and a person must type `restart` in the terminal right before the test.


## Licence

sim-use is licensed under the **Apache License, Version 2.0** — see [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).

sim-use began as a fork of [`cameroncooke/AXe`](https://github.com/cameroncooke/AXe) (MIT, © 2025 Cameron Cooke), cut from AXe v1.6.0 in April 2026 and substantially modified since. It also links against XCFrameworks built from [Meta's idb](https://github.com/facebook/idb) (MIT). The MIT License of both works permits this Apache-2.0 redistribution; their original notices are reproduced in [`THIRD_PARTY_LICENSES`](THIRD_PARTY_LICENSES).
