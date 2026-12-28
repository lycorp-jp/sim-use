---
name: sim-use
description: Drive iOS Simulator, Android emulator/device, and physical iPhone/iPad screens for AI agents. Use when asked to automate a simulator or emulator, drive a real iOS device, tap/swipe/type on a device, describe UI, take a screenshot, or interact with a mobile app.
---

Start at once with `sim-use ui --device <UDID>`. If it fails, run `python3 scripts/preflight.py --device <UDID>` (install, version, device, daemon). `sim-use devices` lists targets; `--device` is optional when only one is running. Android needs `sim-use android init --device <serial>` once.

Physical iPhone/iPad (kind `physical`): only `ui`, `tap`, `long-press`, `swipe`, `touch --down --up`, `scroll`, `gesture`, `button home`, `key`, `key-combo`, `key-sequence`, `type`, `paste`, `keyboard-state`, `wait`, `screenshot`, `install`, `launch`, `terminate` and `app-state` (without `--reset`) work. Read `references/physical-ios.md` first.

## Loop: observe, act, verify

1. **Observe:** `sim-use ui` prints the outline. Each element has an `@N`, some have a `#<id>`; list rows have `#N`. On Android, one list row can show several quoted labels and the numbers can skip. Use the row number or one quoted label with `--label`. The outline can miss a visible control, most often in a web page. Before you choose by position or order, look in a screenshot for controls that the outline does not list.
2. **Act:** choose the first selector that fits:
   - `tap @N` from the latest output
   - `tap '#<id>'`
   - `tap --label 'X'`, `--label-contains 'X'`, `--label-regex '^X \d+$'`; narrow with `--element-type Button` or `--frame minY=0.7r`
   - `tap --point x,y` with the numbers of the outline, only when the element is not listed
3. **Verify:** read what the action printed. Success of a command only means that it was sent.

On iOS Simulator, tap the `StatusBar` number to scroll to the top where supported. Numbers can skip. The return button stays separate. For individual labels and IDs, see `ui --json --no-raw`.

**What an action prints.** It waits until the screen rests, up to 3 s (if yours prints nothing about the screen, run `ui` after each action):
- *Lines that differ:* your `@N` stay valid, new elements have new numbers.
- *A whole new screen:* only the new `@N` are valid.
- *`sent, no change`, `not settled`, `result unknown`,* or text was entered: wait for the result if needed, then run `ui`. Do not send the action again before that.
- For web taps on iOS Simulator, prefer `tap @N` or `tap --label 'X'` with the default wait and add `--expect` when a new label confirms the result. If a web tap opened the address bar, the page may already have acted on the touch. Check the result before tapping again.

**Tap and confirm in one command** when you know the result:
- `sim-use tap @N --expect 'Order placed'`: an element with this name must appear. Also `--expect-id`, `--expect-label-contains`.
- `sim-use tap @N --expect-gone 'New order'`: for another page, a name that only the old page has. Not its title, which often becomes the back button.
- *Exit 0:* confirmed; use the printed `@N`. *`The action was sent once, but …`:* read what changed, do not tap again before you know what it did. *`Nothing was sent`:* the screen already shows that result; name another one.

**Late results of other actions:** use `wait`, not `sleep`:
- **Same page:** `sim-use wait --label 'X' --device <id> && sim-use ui --device <id>`. Add `--absent` to wait for X to go away.
- **Another page:** `sim-use wait --label 'X' --absent --device <id> && sim-use ui --device <id>` with a label unique to the old page that really goes away. Elements of the new page can appear while the old one is still listed, also when the action said `settled` (long animations). The new page can still be loading.
- `wait` does not renumber your `@N`: if the screen changed during the wait, run `ui` before you use one.
- Android: `wait` before you read right after a tap. Wake a sleeping device first. Use `swipe` for a swipe lock; ask a person to unlock a PIN, pattern or password lock.

**Keep output small:**
- Use the text outline, also to check typed text. `--json --no-raw` can be ten times larger; use it only for exact frames or text that the outline cut (labels at 60 characters, values at 30).
- Take a screenshot only for a visual question (color, image, layout) or a control that `ui` does not list.
- When `screenshot` prints ``same coordinates as `ui` `` (on stderr; with `--json`: `matchesUI`), use a point of the image for `--point` as it is. When it prints a size and `not the coordinates`, do not convert: follow the `[i]` line. An older version prints no size: there an iOS image is in pixels, so divide by the screen scale (often 3).
- If small text in the image is not readable: `sim-use screenshot --full-resolution`. Do not take points from that image.
- Skip `ui` when an action lists all changes and the numbers are still usable. Do not run `ui` twice without an action or a wait between.

## Common moves

| Task | Command |
|---|---|
| Open an app | `sim-use launch com.example.app` prints the first screen; `--restart` for a new process |
| Stop, install | `sim-use terminate com.example.app`, `sim-use install MyApp.app` (or `.apk`). Not `simctl` or `adb`: their stop looks like a crash |
| Scroll down the page | `sim-use scroll down`. `ui` ends with `More below` when it knows that there is more |
| Find a row | `sim-use scroll down --until "Option 28"` or `scroll up --until-id sheet-row-13` |
| Swipe | `sim-use swipe --from 50,500 --to 350,500` |
| Type ASCII | `sim-use type 'hello'` |
| Unicode text | Focus first. Android uses `sim-use type 'こんにちは'`. iOS uses `sim-use paste 'こんにちは'` (`--replace` is simulator-only) |
| Buttons | `sim-use button home`, Android `button back` |
| Known steps in one call (iOS) | `sim-use ios batch`, see `references/batch-reference.md` |
| Rotate, fold (iOS) | `sim-use ios rotate landscape-left`; iPhone Duo: `sim-use ios fold open`; then `ui` |
| Record | `sim-use record-video --output demo.gif`; stop with SIGTERM, never SIGKILL |

Scroll in reading order. Use `--in x,y,width,height` for one list. If the error names parts side by side, copy the `--in` of the part that has your target. If iOS Simulator warns that a swipe could activate a control, check `ui` and enlarge `--in` only if it stays inside the list. Tap the returned `@N` only if the match is unambiguous. On an unknown result read `ui` before acting again. `--timeout` covers the whole search. Increase it for slow reads. If the screen keeps changing, wait for it to settle first. If `scroll` is absent from top-level help, use `swipe` inside the list and check `ui`.

For a keyboard key, use `key`, `key-sequence` or `key-combo` with USB HID codes. See `references/cheatsheet.md`. If the installed CLI lacks these top-level commands, use `sim-use ios key`, `ios key-sequence` or `ios key-combo` on the simulator. On older Android clients use `type` for text and `button` for navigation. Check support before sending any input.

`sim-use --help` lists all verbs. `sim-use <verb> --help` has the options of the installed version and wins over any file here. `references/cheatsheet.md` has examples (pinch, long press, keys). If you do not have the `references/` files, `sim-use init` installs them next to this one.

Text: verify the field after `paste`. If paste may have been sent, do not repeat it unless you can confirm the text is missing. If it refuses, do not work around it. Keep secrets out of commands; pipe them with `--stdin`. Details: `references/pitfalls.md`.

## When something is wrong

**`PROCESS DISAPPEARED` or `CRASH DIALOG DETECTED`: stop.** The app probably crashed. Do not relaunch it and do not touch the dialog. Report the banner to the user and wait for instructions (`references/crash-awareness.md`).

Follow the `hint` of an error and any `[i]` line. Then look up the symptom in `references/pitfalls.md`.

- **Wrong element or `multipleMatches`:** narrow with `--element-type` or `--frame`.
- **A visible control is not listed:** On iOS simulators try `sim-use ui --deep-read on`. If still missing, check a screenshot. Use `--point` only if the coordinates match `ui`.
- **`App:` names another app:** an alert or a share sheet is on top. Handle it first.

Ask the user before a destructive action (delete data, uninstall), and after 3 tries without progress. Before you report success, confirm the final screen.
