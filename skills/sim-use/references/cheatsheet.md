# sim-use Command Cheatsheet

Examples only. `sim-use <verb> --help` has the options of the installed version.

## Command namespaces

| Namespace | Scope | Examples |
|---|---|---|
| `sim-use <verb>` | Cross-platform (iOS + Android) | `ui`, `tap`, `scroll`, `swipe`, `type`, `button`, `key`, `key-combo`, `key-sequence`, `gesture`, `screenshot`, `record-video`, `stream-video`, `launch`, `terminate`, `install`, `app-state` |
| `sim-use ios <verb>` | iOS Simulator only | `batch`, `rotate`, `fold` |
| `sim-use android <verb>` | Android device only | `init`, `devices`, `ping` |

A Linux build drives Android only: `sim-use ios …`, `record-video`, `stream-video`, `viewer` and `init` are absent, `sim-use devices` lists Android devices only, and every verb needs `--device <serial>`.

On macOS, `sim-use init --client codex` installs this skill in `~/.codex/skills/sim-use`. Automatic detection checks only `~/.claude` and `~/.agents`.

## Device resolution

`--device` is optional. Resolution order: `--device` flag → `$SIM_USE_DEVICE` env → only live daemon → only booted simulator.

When multiple devices exist, pass `--device <UDID>` explicitly. Run `sim-use devices` to list all connected devices across platforms.

## Apps

```bash
sim-use install build/MyApp.app         # .apk on Android; stops the app, keeps its data, does not launch it
sim-use launch com.example.app          # prints the first screen with @N; a running app comes to the front
sim-use launch com.example.app --restart -- -SkipOnboarding YES   # app arguments: iOS only
sim-use terminate com.example.app       # not running is not an error
```

If `launch` says that the process exited, treat it as a crash: see `crash-awareness.md`. If it says that another app is in front, do not launch again: the printed screen is an alert to answer, or the app is still starting and `sim-use ui` shows it a moment later.

## Selectors

```bash
sim-use tap @5                          # alias from last `ui` snapshot
sim-use tap '#3'                        # 3rd cell of dominant list
sim-use tap '#2@2'                      # 2nd cell of 2nd list (quote for shell)
sim-use tap '#settingsButton'           # AXUniqueId (live AX lookup)
sim-use tap --id Safari                 # by accessibility identifier
sim-use tap --label "General"           # by exact label
sim-use tap --label-contains "Order"    # substring match
sim-use tap --label-regex '^Chat.*\d+$' # ICU regex
sim-use tap -x 100 -y 200              # outline coordinates (last resort; any orientation)
sim-use tap --point 100,200             # same, pair form
sim-use tap -x 100 -y 200 --coordinate-space native   # device-native portrait points
```

## Disambiguating with --frame

Narrow matches by screen region when selectors collide:

```bash
sim-use tap --label 'Tab' --frame minY=0.7r    # bottom 30% of screen
sim-use tap --label 'Tab' --frame maxY=0.2r    # top 20% of screen
sim-use tap --label 'OK' --frame 'minX=200,maxX=400,minY=600,maxY=700'
```

- Values: absolute pixels (`700`) or fraction with `r` suffix (`0.7r`).
- Keys: `minX`, `maxX`, `minY`, `maxY`. Each appears at most once.
- Composes with all selectors and `--element-type`.

## Text input

```bash
sim-use type 'Hello World!'                    # iOS HID (ASCII) or Android text (Unicode)
printf '%s' "complex text" | sim-use type --stdin     # stdin for shell-sensitive text
# iOS Simulator only
sim-use paste 'こんにちは 🎉'                    # focused caret/selection; either iOS host
sim-use paste 'text' --replace                  # Select All then native Paste
sim-use paste 'text' --via-menu --target-id <id>  # explicit iOS target
sim-use paste --file body.txt                   # UTF-8, including multiline text
```

With 0.16.1 and later, `type --stdin` and iOS Simulator `paste --stdin` reject invalid UTF-8 and preserve line endings. A final LF sends Return with iOS `type` and is part of the text sent to Android fields; use `printf '%s'` instead of `echo` to omit it. Normalize CRLF to LF before iOS typing. Stdin does not extend the iOS keyboard's character set.

iOS `type` diagnostics omit input text in 0.16.1 and later; older builds can print it. Keep secrets out of command arguments and diagnostic output.

- iOS: both modes work with software or hardware keyboards. Default paste preserves the focused field's caret and selection; explicit targeting can move them. Native editing rules apply. Verify the field and avoid concurrent shared-clipboard writers.
- Android: Use `type` for Unicode or `android type --clear` for replacement. Only a host refusal that explicitly says `clipboard untouched` guarantees no clipboard access. Older builds can overwrite it even on failure, including `paste_unsupported`.

## Gestures and timing

```bash
sim-use scroll down                 # show more below
sim-use scroll up --until "Privacy" # search above
sim-use swipe --from 50,500 --to 350,500
sim-use long-press @5               # default 0.8s hold
sim-use long-press --label "Photos" # selector targeting
sim-use long-press @5 --duration 1.2  # custom hold time
sim-use tap @5 --duration 0.05      # a longer hold, for a control that ignores a short touch
sim-use tap @5 --pre-delay 0.3      # wait before tapping
```

`long-press` is sugar over `tap --duration 0.8`. Same targeting surface as `tap`. Use for action menus, launcher popups, drag-handle activation.

On Android, a menu or bubble above the page is in a `[Popup …]` region. The page is listed too when it can still get taps, but such a tap may only close the popup. Elements under the popup are not listed.

Add `--max-scrolls 4` to limit a search. With `--json`, check `data.matches` and use the unique match’s `aliases.at` for the next tap.

## Pinch and rotate (two-finger gestures)

```bash
sim-use gesture pinch-out                             # zoom in (default scale 2.0)
sim-use gesture pinch-in                              # zoom out (default scale 0.5)
sim-use gesture pinch-out --scale 3.0 --radius 60     # wider zoom, smaller start circle
sim-use gesture rotate-cw                             # clockwise 90° (default)
sim-use gesture rotate-ccw --angle 45                 # counter-clockwise 45°
sim-use gesture pinch-out --center-x 200 --center-y 400  # off-center pivot
```

| Parameter | Default | Description |
|---|---|---|
| `--scale` | 2.0 (out) / 0.5 (in) | End radius / start radius ratio |
| `--angle` | 90 | Rotation sweep in degrees |
| `--center-x/y` | screen center | Pivot point (pixels) |
| `--radius` | 80 | Start radius (pixels) |
| `--steps` | 10 | Interpolated HID Move events (iOS only) |
| `--step-ms` | derived from duration/steps | Sleep between Move events (iOS only) |

## Multi-touch (low-level)

For gestures the presets don't cover, use `multi-touch` directly with two contact points:

```bash
# Pinch-zoom in by moving two fingers apart vertically
sim-use multi-touch \
  --x1 195 --y1 472 --x1-end 195 --y1-end 322 \
  --x2 195 --y2 472 --x2-end 195 --y2-end 622 \
  --steps 10 --step-ms 30
```

Also available: `tap --fingers 2` and `long-press --fingers 2` for two-finger tap/hold.

## Touch (low-level, single finger)

```bash
sim-use touch -x 150 -y 250 --down                # touch down only
sim-use touch -x 150 -y 250 --up                  # touch up only
sim-use touch -x 150 -y 250 --down --up            # tap
sim-use touch -x 150 -y 250 --down --up --delay 1.0  # long press
```

Android and physical iOS devices take only the forms with `--down --up` together.

## Screenshots and video

```bash
sim-use screenshot --output shot.png                    # iOS Simulator: size and orientation of `ui`; stderr says if the coordinates match
sim-use screenshot --full-resolution --output shot.png  # iOS Simulator: every pixel, to read small text; Android and physical devices always do this
sim-use record-video --output recording.mp4             # H.264, 30 fps default; Ctrl+C to stop
sim-use record-video --output smooth.mp4 --fps 60       # iOS: constant rate up to 60 fps (Android ignores --fps, native rate)
sim-use record-video --output demo.gif                  # animated GIF (inferred from extension, or --format gif); 10 fps + 0.5 scale defaults; add --gif-markers for START/END boundary cards; transcoded after Ctrl+C
sim-use stream-video --format h264 | ffplay -f mpegts -probesize 32768 -i -  # live H.264 preview in MPEG-TS (both platforms); iOS constant --fps (default 30), Android native VFR (a still screen sends no new frames)
# mjpeg includes HTTP headers. Do not pipe it directly to ffmpeg -f mpjpeg.
sim-use stream-video --format h264 | ffmpeg -f mpegts -i - -c copy out.mp4
sim-use stream-video --fps 10 --format mjpeg > out.mjpeg  # screenshot-loop JPEG stream; DEPRECATED on iOS (use h264), kept on Android for devices without screenrecord
```

### Stopping a backgrounded recording

Send `SIGTERM` and `wait` — do **not** `SIGKILL`, which skips the MP4 trailer and produces an unplayable file.

```bash
sim-use record-video --output recording.mp4 &
PID=$!
# ... drive the simulator ...
kill -TERM "$PID"
wait "$PID"               # blocks ~50–150 ms while the trailer is written
```

## Rotate and fold (iOS)

```bash
sim-use ios rotate landscape-left       # interface names, as the `App:` header prints them
sim-use ios fold closed                 # iPhone Duo: closed | open
sim-use ios fold                        # report which display is active
```

Run `ui` again after a rotation or a fold.

## Batch (iOS only)

```bash
sim-use ios batch --device <UDID> \
  --step "tap --id SearchField" \
  --step "type 'query'" \
  --step "key 40" \
  --wait-timeout 5
```

- One step source per run: `--step`, `--file`, or `--stdin`.
- `--wait-timeout` makes selector taps poll for the element.
- `--ax-cache perStep` refreshes the AX snapshot between steps.
- Do not put `--device` inside step lines.
- See `references/batch-reference.md` for full semantics, flags, and examples.

## Daemon

```bash
sim-use daemon status
sim-use daemon stop --device <UDID>
sim-use daemon stop --all
SIM_USE_NO_DAEMON=1 sim-use ui     # bypass daemon for one call
```

Daemon is iOS-only (auto-spawned, 600s idle TTL). Android commands go through adb directly.

## Keyboard

All platforms use USB HID codes. HID Home (74) moves the caret. Use
`button home` to leave the app. For text use `type`. Check the effect with
`ui` before another action. If the result is unknown, do not replay it.

```bash
sim-use key 40 --device "$UDID"                          # Enter
sim-use key 42 --duration 1 --device "$UDID"             # Android 15+ for a timed hold, less than 5 s on a physical iOS device
sim-use key-sequence --keycodes 4,5,6 --device "$UDID"   # A, B, C
sim-use key-combo --modifiers 224 --key 4 --device "$SERIAL"  # Android 13+ Ctrl+A
sim-use ios key-combo --modifiers 227 --key 4 --device "$UDID" # Simulator Cmd+A
```

On Android, Command maps to Meta. Use Ctrl for the usual editing shortcuts.
Codes outside 4–49, 51–99, 103 and 224–231 fail before the first press.
For an older CLI that lists keyboard commands only under `ios`, keep the
`ios` prefix on the simulator. That CLI cannot send these keys to Android.

### Common keycodes

| Key | Code | Key | Code | Key | Code |
|---|---|---|---|---|---|
| Enter | 40 | Escape | 41 | Backspace | 42 |
| Tab | 43 | Space | 44 | a | 4 |
| LeftGUI (Cmd) | 227 | LeftShift | 225 | LeftCtrl | 224 |
| LeftAlt | 226 | F1 | 58 | F12 | 69 |

## Timing parameters

| Parameter | Range | Description | Available on |
|---|---|---|---|
| `--pre-delay` | 0–10s | Delay before action | tap, swipe, gesture |
| `--post-delay` | 0–10s | Delay after action | tap, swipe, gesture |
| `--duration` | 0–10s | Action duration | swipe, gesture, button, key, tap |
| `--delay` | 0–5s | Between-item delay | key-sequence, touch |

## UDID auto-resolution

`--device` is optional. Resolution order:

1. Explicit `--device <UDID>` flag
2. `$SIM_USE_DEVICE` environment variable
3. The only live sim-use daemon under `/tmp/sim-use-<uid>/` (<1 ms), without the input helper of a physical device
4. The only simulator with `state == "Booted"` via `xcrun simctl list` (~150 ms)

Edge cases:
- **Stale daemon**: if you shut down a simulator outside sim-use but its daemon is still alive, the next command fails loudly — run `sim-use daemon stop --all` then retry.
- **Multiple daemons + multiple booted**: falls through to step 4 and errors with a disambiguation message listing all booted devices.
- For CI fan-out (many simulators in parallel), keep `--device` explicit.

## --json envelope

Every command supports `--json`. Shape: `{ "ok": true/false, "data": {...}, "error": "...", "hint": "..." }`.

The `hint` field on errors contains actionable guidance (e.g. each match as `'label' [Type] #id` on `multipleMatches`). Use it for self-correcting retries.

`"usage": true` (exit code 64) means that the command line is wrong and nothing ran. Correct the command from `error` and `hint`; do not retry it as it is. Older versions print this error only on stderr.

Frames (`entries[].frame`, `screen`) are in platform units: iOS points, Android pixels. Check the `platform` field before you do math on coordinates.

For `ui --json`, prefer `data.outline` / `data.entries` / `data.lists`. The `data.raw` field is the full AX tree (~3x larger); pass `--no-raw` to omit it in agent loops (on older binaries without the flag, use `jq 'del(.data.raw)'`).
