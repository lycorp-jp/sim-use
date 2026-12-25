---
name: sim-use
description: Drive iOS Simulator, Android emulator/device, and physical iPhone/iPad screens for AI agents. Use when asked to automate a simulator or emulator, drive a real iOS device, tap/swipe/type on a device, describe UI, take a screenshot, or interact with a mobile app.
---

## 0. Preflight

Before first interaction with a device, run the preflight check:

```bash
python3 scripts/preflight.py --device <UDID>
```

This verifies sim-use is installed and compatible with the skill, the device is reachable, and the daemon is healthy. If you don't have the script, do the checks manually:

1. `sim-use --version` — confirm sim-use is on PATH and supports the skill's documented commands.
2. `sim-use devices` — confirm the target device is listed and booted/connected.
3. `sim-use ui --device <UDID>` — confirm you can read the screen.

A `WARN  UI content` line still passes preflight: the read works, but the outline can miss app controls. See the *Pitfalls* index.

`--device` is optional when only one simulator is booted or one daemon is running. For Android, run `sim-use android init --device <serial>` once to install the bridge APK. Attached physical iPhones/iPads appear in `sim-use devices` with kind `physical` and route through the top-level verbs too — but only `ui`, selector-based `tap` and `screenshot`; every other verb rejects on that target. See *Physical iOS devices* below before driving one. A Linux build of sim-use drives Android only: `sim-use ios …`, `record-video` / `stream-video`, `viewer` and `init` are absent there, every verb needs `--device <serial>`, and `sim-use devices` lists Android devices only.

## 1. The observe-act loop

Every interaction follows the same cycle: **observe → act → verify**.

### Observe

```bash
sim-use ui --device <UDID>
```

Read the outline. Each element has an `@N` alias and optionally a `#<id>` identifier. List cells carry `#N` (dominant list) or `#N@M` (scoped).

Frames in the JSON output (`--json`: `entries[].frame`, `screen`) are in platform-native units — iOS **points**, Android **pixels**. Key off the envelope's `platform` field before doing math on coordinates across platforms. Always pair `--json` with `--no-raw` — see *Keeping output small* below.

### Act

Pick a selector, in order of preference:

| Selector | When to use |
|---|---|
| `tap @N` | Use the latest `ui`. If verification fails, read again and choose a fresh alias. |
| `tap #<id>` | Stable across minor layout changes. Paste from the outline. |
| `tap --label 'X'` | Scripted flows. Combine with `--wait-timeout` for transitions. |
| `tap --label-regex '...'` | Dynamic labels with counters/timestamps. Anchor with `^...$`. |
| `tap --label-contains 'X'` | Substring match when exact label is unknown. |
| `tap -x N -y N` / `tap --point x,y` | Last resort for elements with no AX data. Takes the numbers the outline prints, in any orientation and on any display; `--coordinate-space native` is for device-native portrait points. |

Disambiguate collisions with `--element-type` or `--frame minY=0.7r` (see `references/cheatsheet.md`).

### Verify

Always verify after acting — commands are fire-and-forget:

```bash
sim-use ui --device <UDID>       # read the new screen state
sim-use screenshot --device <UDID> --output after.png
```

### Keeping output small

Every byte of command output you read costs context. Defaults that keep the loop cheap:

- Prefer the default text outline over `--json`. The outline carries everything a tap needs (`@N` / `#<id>` aliases, roles, frames, states); reach for `--json` when you need structured fields for coordinate math (`entries[].frame`, `screen`) or full untruncated text (the outline truncates labels at 60 graphemes, `value=` at 30).
- When you do use `--json`, add `--no-raw`. `data.raw` is the raw accessibility tree — typically the bulk of the envelope's bytes, and useful only for debugging sim-use itself.
- One `ui` per action: the Verify read of step N is the Observe read of step N+1. Don't run a second `ui` in between.
- Verify with the text outline, not a screenshot. Reading a screenshot costs several times more than a typical outline; take one only when the check is genuinely visual (colors, images, layout).
- Read what an action prints before you run `ui` (releases after 0.16.2): an action waits until the screen stops changing and compares it with your last `ui`. After a small change it prints the lines that differ: your `@N` still name the same elements, and new elements have new, higher numbers. After a large change, or when another app is in front, it prints the whole new screen with new `@N`; the old ones name nothing then. `#N` is the place of a row and follows the screen, so prefer `@N` after an action that changed a list. Run `ui` only when the output asks for it (`not settled`, `result unknown`, text entry, a screen that may still be loading). `sent, no change` does not prove that nothing happened: wait for the result. A read during a transition can list elements of two pages. This can happen after `--no-wait`, when a screen changes by itself, and when a page animation is longer than about 1 s, even if the action says `settled`. When a result mixes two pages, run `wait --label 'X' --absent` with an element that only the old page has, then `ui`.
- To wait for a late result, use `sim-use wait` when `sim-use wait --help` works (releases after 0.16.2): `wait --label 'X'` until an element appears, `wait --label 'X' --absent` until it goes away, `wait --stable` until two reads list the same elements in the same places (stable alone can return before a change starts or in the middle of a long animation, and it does not see pixels). When an action opens another page, use `--absent` with an element that only the old page has and that really goes away: elements of the new page can appear while the old one is still listed. The new page can still be loading then. It reads until the condition holds and sends nothing. It does not renumber your `@N`, but after the screen changed run `ui` again before you use them. On Android, read the screen right after a tap only after `wait`: an immediate `ui` can still show the old screen. With an older sim-use: on iOS `tap --label 'X' --wait-timeout 3`, on Android `sleep` between commands.
- For a known multi-step sequence on iOS, use `sim-use ios batch` (see `references/batch-reference.md`) — one invocation, one output.

### Common moves

| Task | Command |
|---|---|
| Scroll down | `sim-use gesture scroll-up --device <UDID>` (scroll-up = content moves up = page down) |
| Type from a pipe | For Android replacement, check `sim-use android type --help` for `--stdin` before using `android type --stdin --clear`. Have the source emit exact UTF-8 without an extra newline. Keep credentials out of shell commands. |
| Type text | `sim-use type 'hello' --device <UDID>` |
| Paste Unicode | Focus the field, then `sim-use paste 'こんにちは 🎉' --device <UDID>`; iOS works with Simulator.app or Device Hub, in either keyboard mode |
| Hardware button | `sim-use button home --device <UDID>` |
| Android back | `sim-use button back --device <UDID>` |
| Wait for animation | `sim-use wait --stable --device <UDID>`, or for a page change `sim-use wait --label 'only on the old page' --absent --device <UDID>` (releases after 0.16.2); otherwise `sleep 0.4` between commands, or `--pre-delay 0.5` |
| Toggle/switch | `sim-use tap @N --device <UDID>` (releases after 0.16.2 touch the switch of a row and hold briefly); otherwise tap the switch itself by `--point` with `--duration 0.05` |
| Swipe | `sim-use swipe --from 50,500 --to 350,500 --device <UDID>` |
| Pinch zoom in | `sim-use gesture pinch-out --device <UDID>` (two-finger spread) |
| Rotate (two-finger gesture) | `sim-use gesture rotate-cw --angle 90 --device <UDID>` |
| Rotate the device (iOS) | `sim-use ios rotate landscape-left --device <UDID>` — interface names as the `App:` header prints them; re-run `ui` after |
| Fold / unfold (iPhone Duo) | `sim-use ios fold closed\|open --device <UDID>`; `sim-use ios fold --device <UDID>` reports which display is active; re-run `ui` after |
| Record evidence GIF | `sim-use record-video --output demo.gif --device <UDID>` — stop with SIGINT/SIGTERM (never SIGKILL); transcodes after stop; auto-plays inline in PRs; add `--gif-markers` for START/END loop-boundary cards |

### Paste on iOS simulators

Prefer `paste` for Unicode and IME-safe text. The default preserves the focused field's caret and selection. `--replace` selects all first. Use `--via-menu --target-id <id>` or `--target-x/--target-y` to focus a target explicitly. Both paths use the native Paste action; no hardware-keyboard or sync-setting change is needed. In a web page, default paste works only in an empty field; if the field has text, use `--replace` or `--via-menu`, unless its edit menu is already open.

For multiline or shell-sensitive text, use `printf '%s' "$TEXT" | sim-use paste --stdin --device <UDID>` or `paste --file <path>`. The control's native rules still apply, including single-line normalization and smart-paste spaces. `--replace` fails before Paste if Select All is unavailable and the field is not confirmed empty through accessibility. Never treat that refusal as a successful replacement. Unknown or ambiguous menu provenance is also refused; do not bypass that refusal by tapping a same-label app button. Always verify the actual field. If the command reports that Paste may have been sent, check the field before retrying; it does not automatically resend Paste.

Shared clipboard sync can also overwrite the Mac and other devices. Keep one clipboard writer active. sim-use serializes its own paste operations and checks for unexpected readback, but cannot prevent external writes. Never print unrelated clipboard data or restore an old backup over newer external content.

Batch paste supports default, replacement, files and explicit menu targets; `paste --stdin` is not a batch step because stdin belongs to the batch. A failed batch is not automatically replayed after a transient boot-readiness error. Inspect the UI and completed steps before retrying, including with `--continue-on-error`.

### Physical iOS devices (experimental)

The top-level verbs route a physical UDID automatically, but only three of them: `ui`, `tap` (`#<id>` / `--id` / `--label` / `--label-contains` / `--element-type` forms) and `screenshot`. **Never assume capability parity with the simulator** — every other verb or form (coordinates, `@N`/`#N` aliases, swipe/gesture/multi-touch, type/paste, recording, `--value`/`--label-regex`/`--frame`/`--duration`/`--wait-timeout`) rejects with the reason and the nearest alternative in the `hint`; read it instead of retrying. The `sim-use ios-device` namespace is the physical-only peer of `ios`/`android` (same verbs, plus ECID addressing and tree-tuning flags).

**Hard requirement for `ui` / `tap`:** the device must be paired, trusted, unlocked and in Developer Mode, and the foreground target app must be development-signed with `get-task-allow=true`. A Release-configuration binary installed with a Development profile is supported. Distribution/Ad Hoc, TestFlight, App Store and system apps are unsupported; do not retry them or claim success. sim-use itself installs and signs no runner and needs no Developer Disk Image. `screenshot` is exempt from the signing rule — it runs over CoreDevice and captures any screen, system apps included.

```bash
# Physical-device preflight — physical rows carry kind `physical`
sim-use devices

# Observe → act → verify, same loop and verbs as the simulator
sim-use ui --device <UDID>
sim-use tap --label "Friends" --element-type Button --device <UDID>
sim-use ui --device <UDID>

# For dynamic labels
sim-use tap --label-contains "Reply" --element-type Button --device <UDID>

# By stable identifier (the #id shown in ui) — positional or --id
sim-use tap '#BackButton' --device <UDID>

# Screenshot — any screen, not limited to development-signed apps
sim-use screenshot --output shot.png --device <UDID>
```

Rules for this experimental surface:

1. **Treat hierarchy errors as capability failures.** If the command says the hierarchy is unavailable, confirm the screen is unlocked and inspect the installed app's final `get-task-allow` entitlement. Do not fall back to coordinates or focus walking.
2. **Tap by `#id` or label, not `@N`.** Element handles expire with the DTX connection, so there is no `@N` alias (nor coordinates — no geometry). Use the `#id` shown in the outline (positional `#<id>` or `--id`) — it is stable and the best choice when a label is dynamic — or `--label` / `--label-contains`, with `--element-type` to disambiguate. The navigation-bar back button appears as a normal `Button "<previous screen title>" #BackButton`; go back by tapping `#BackButton` (or the shown label) like any other element — no special "back" verb.
3. **Always verify.** Activate is fire-and-forget. Re-run `sim-use ui` and confirm the expected state before continuing.
4. **Respect the capability rejections.** A `not supported on physical iOS devices` error is a statement about the channel, not a transient failure — follow its hint (usually `ui` + `tap '#<id>' / --label`) instead of retrying or substituting a lookalike form. `--json` works on every verb with the standard `{ok, data}` envelope; physical results carry `"kind":"physical"` and omit geometry fields (`screen`, `x`/`y`).
5. **Budget seconds, not milliseconds.** A full tree takes a few seconds. `sim-use ios-device ui --fast` is quicker but omits nested elements; do not poll in a tight loop.

If `ui` succeeds with zero elements or `tap` prints success for a missing/ambiguous label, treat it as a sim-use bug; the command is expected to fail loudly instead.

## 2. Pitfalls

Quick symptom index — see `references/pitfalls.md` for detailed recipes.

| Symptom | Cause | Fix |
|---|---|---|
| `tap --label` hits wrong element | Label collision (e.g. header and tab bar share text) | Add `--frame minY=0.7r` or `--element-type` to narrow |
| `tap @N` fails after navigation | Alias cache is stale | Re-run `ui` before tapping |
| iOS simulator: you can see a control that `ui` does not list (a place on a map, a link in a text) | The app gives it only to a test client. `ui` reads that deeper tree by itself when it sees a sign of it, and then prints `Deep read: …` | `sim-use ui --deep-read on` when `sim-use ui --help` lists the option (releases after 0.16.2). Later commands keep the value until the next `ui` |
| `App:` line shows wrong app | System layer (alert, share sheet) is on top | Dismiss it first, then re-run `ui` |
| `multipleMatches` error | Several elements share the selector | Use `--frame`, `--element-type`, or a more specific selector |
| Tap lands but nothing happens | Animation in progress, or element not yet interactive | Add `--pre-delay 0.3` or `--wait-timeout 3` |
| iOS: `paste` fails or text is missing | No focused field, a custom edit menu, a paste prompt, or an external clipboard writer | Focus the field, or use `paste --via-menu --target-id <id>`; inspect prompts and verify the actual field. Do not switch to `type` as a Unicode substitute |
| Android: `paste` denied | Background clipboard access blocked | Use `type` instead |
| Outline shows `U+FFFC` in label | iOS icon placeholder character | Match with `--label-regex` excluding the prefix |
| `[i] … covers ~N% of the screen` warning (text output, or `--json` top-level `advisory` key) | The selector resolved to a near-full-screen wrapper (common on Flutter/canvas UIs) and the tap hit its center, likely missing the intended control | Re-run `ui` and target the control via `@N`/`#<id>`, or pass explicit `-x/-y`/`--point` |
| `[i] Screen orientation could not be confirmed…` / `…target rechecked…` advisory | Device/app is rotated (the `App:` header shows a tag like `(landscape-right)`) and orientation self-calibration couldn't verify the mapping, or the `@N` snapshot predates a rotation | Check the result with `ui` before any further action; selectors handle rotation automatically once calibration succeeds. Explicit `-x/-y`/`--point` take outline (visual-space) coordinates and ride the same calibration; `--coordinate-space native` is for device-native portrait points |
| Outline is empty or misses visible app controls, or `[i] … recovered from other processes …` advisory (`--json`: `advisory.kind: remote_content_recovery`) | The app exposed an empty accessibility tree. Normal for a system picker. Otherwise, on an iOS simulator, a likely cause is that app accessibility was off when the app launched | Compare the outline with the screen. If controls are missing, see [Missing app controls](references/pitfalls.md#missing-app-controls-in-the-outline) |
| iOS: `[i] Some elements belong to another process and their place on the screen is unknown` advisory (`--json`: `advisory.kind: remote_frames_unknown`), or a tap fails with `Matched element has no frame` | Another process draws a part of the screen, and sim-use could not find where | Take a `screenshot` and tap with `-x/-y` |
| iOS: `ui` fails with `No translation object returned for simulator <UDID> for the frontmost application` on every screen, while `screenshot` and `ui --point` still work | The simulator's accessibility bridge (`CoreSimulatorBridge`) is stale | Follow the error's hint: run `xcrun simctl spawn <UDID> launchctl stop com.apple.CoreSimulator.bridge` (launchd restarts it at once), then retry `ui`. Right after a boot, wait a few seconds and retry first |
| iOS: the `ui` header ends in `inner display`, `cover display` (older builds: `display LCD-1` for inner), or `display Resizable 560x874` | The app is on the named Duo screen or an Xcode 27 Resize Mode display. An active inner screen does not prove a fully open hinge. `--json` keeps raw names; `data.display` is absent on the main/cover screen. Touch, `ui`, `ui --point`, `screenshot` and `record-video` / `stream-video` (`h264`, `bgra`) route automatically | Work as usual — selectors and `@N` land on that display; the vertical bar of an iOS 27.1 SDK app (back button, tabs) is listed last as `[Trailing …]` / `[Leading …]`. Explicit `-x/-y` take the numbers `ui` prints there; `--coordinate-space native` means that display's native points. See [iPhone Duo](references/pitfalls.md#ios-iphone-duo-multi-display-simulator) and [Resize Mode](references/pitfalls.md#ios-resize-mode-resizable-app-session) |

## 3. Crash awareness

See `references/crash-awareness.md` for the full protocol. Summary:

sim-use watches for the target process disappearing between commands. When it detects a crash:

```
================ PROCESS DISAPPEARED ================
com.example.app (pid 12345) was alive at the previous command and is GONE now.
```

On Android, `ui` also detects the AOSP system crash dialog directly from the accessibility tree.

**Mandatory response:**
1. **STOP.** Do not silently relaunch or continue.
2. Report the crash to the user with the banner text.
3. Wait for instructions before proceeding.

After an intentional relaunch, call `sim-use app-state --reset` to clear the signal.

## 4. Escalation

Stop and ask the user when:
- A selector collision cannot be resolved with available disambiguators.
- Preflight fails and autofix does not recover.
- The task requires a destructive action (deleting data, uninstalling an app).
- You've retried the same action 3 times without progress.

## 5. Exit checklist

Before reporting a task as complete:
1. Run `sim-use ui` (or `screenshot`) to capture the final state.
2. Confirm the screen matches the intended outcome.
3. If the outcome is ambiguous, show the final `ui` output or screenshot to the user.
