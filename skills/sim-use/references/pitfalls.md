# Pitfalls and Recipes

Detailed solutions for common sim-use issues. SKILL.md has only the most common symptoms; the rest are here. Search this file for the text of the error or of the `[i]` line.

## Label collision

**Symptom:** `tap --label 'X'` hits the wrong element, or returns `multipleMatches`.

**Why:** Multiple elements share the same accessibility label (e.g. a segmented control at the top and a tab bar at the bottom both say "Chat").

**Recipes:**
1. Add `--element-type RadioButton` (or whatever the outline shows) to narrow by type.
2. Add `--frame minY=0.7r` to restrict to a screen region. Use `r`-suffixed fractions for device-independent targeting.
3. Combine both: `--label 'Chat' --element-type RadioButton --frame minY=0.7r`.
4. If the element has a `#<id>` in the outline, use `tap '#<id>'` instead — it bypasses label matching entirely.

## Alias staleness

**Symptom:** `tap @N` fails or taps the wrong element after navigating to a new screen.

**Why:** Numbered aliases refer to the latest full `ui` on this device. A new `ui` can reuse the same number for another element. On iOS Simulator and Android, `tap` and `long-press` check the current target and can follow a moved control. A refusal lists possible matches when available. Two identical buttons can still trade places without an observable change.

**Rule:** Follow what the action printed. If it says that your earlier `@N` still name the same elements, keep them. If it printed a whole new screen, use the `@N` in it. In all other cases, and after a `wait` during which the screen changed, run `sim-use ui` first. Never bypass a refusal by sending the old coordinates.

## Tap hits the center of a wrapper

**Symptom:** A tap prints `[i] … covers ~N% of the screen` (`--json`: the top-level `advisory` key).

**Why:** The selector resolved to an element that fills most of the screen, common in Flutter and canvas UIs. The tap hit its center and likely missed the control.

**Recipe:** Check the result with `sim-use ui --device <UDID>` first. If you confirm that the tap missed, use the intended control's current `@N`, `#N` or `#<id>`, or its verified position with `--point`.

## iOS: rotated simulator

**Symptom:** The `App:` header shows an orientation tag like `(landscape-right)` or `(portrait-upside-down)`, or a tap emits an `[i] Screen orientation could not be confirmed…` advisory.

**Why:** iOS accessibility frames rotate with the app while HID taps target the fixed portrait framebuffer. sim-use bridges the two automatically: every AX-derived tap (`@N`, `#<id>`, `--label` family, batch steps) self-calibrates the current orientation with 1–3 hit-test probes and transforms coordinates before dispatch.

**Recipes:**
1. Normally nothing to do — selectors work in any orientation, and outline/tap coordinates always read in UI space (what you see).
2. The calibration-fallback advisory means the mapping could not be verified (empty or symmetric screen) and portrait was assumed; re-run `ui` and retry, or pass `-x/-y` with `--coordinate-space native` (device-native portrait points).
3. A "snapshot was captured at WxH…" advisory means the device rotated after the last `ui`; re-run `ui` to refresh the `@N` table.
4. Explicit `-x/-y`/`--point`, `swipe`/`touch`/`multi-touch` coordinates and the pinch/rotate centre take outline (UI-space) numbers and go through the same calibration. `--coordinate-space native` turns it off: the numbers are then device-native portrait points.
5. `batch` calibrates once per run. If a step rotates the device (or navigates to a screen that forces a different orientation), later selector steps may mis-target — split the flow into separate batches around the rotation.

## iOS: Resize Mode (resizable app session)

**Symptom:** The `ui` header ends in `display Resizable 560x874` (`--json`: a `data.display` object with `kind: virtual` and `resizableSession`), its size is not a real device size, and `screenshot` prints `[i] Captured the 'Resizable' display …`.

**Why:** Xcode 27 can move the frontmost app of an iOS 27+ simulator onto a virtual display named `Resizable` and give it any size (Device Hub's resize button, or `xcrun devicectl device appResize start`). sim-use detects the session and routes touch input, hit-tests, screenshots and video to that display. Issue: https://github.com/lycorp-jp/sim-use/issues/143.

**Recipes:**
1. Work as usual: `ui`, selectors, `@N`, `tap`, `swipe`, `gesture`, `type` and `screenshot` all act on the resized app. The `App:` header is the only place the scene's *actual* size shows — `appResize set` reports the size it asked for, which the scene may snap away from.
2. Explicit `-x/-y` are scene points (the scene is never rotated).
3. `record-video` and `stream-video --format h264|bgra` capture the scene (its size at the display scale, cut from the canvas). The screenshot-based `stream-video` formats (`mjpeg`, `raw`, `ffmpeg`) read the main display only and refuse.
4. The check costs one `devicectl` query per device per 5 s. A `ui` or selector tap whose root changed size re-reads it at once, so a session that just started or ended is noticed by the next `ui`. A raw `-x/-y` tap with no `ui` in between can see the previous answer for up to 5 s. `SIM_USE_RESIZE_SESSION_CHECK=0` disables the check; the per-device daemon reads it at spawn time.

## iOS: iPhone Duo (multi-display simulator)

**Symptom:** The `ui` header names `inner display` (for example `App: Settings  951x669  (landscape-left, inner display)`) or `cover display`. Older builds use `display LCD-1` for the inner screen. `--json` keeps raw names and ids; `data.display` is absent on the main/cover screen.

**Why:** The iPhone Duo simulator (Xcode 27.1) has two integrated displays: the primary cover and the inner panel. sim-use uses inner/cover aliases only for a verified Duo device type and valid two-panel topology; unknown layouts keep system names. The active screen is not a hinge measurement: a half-open device can use the inner screen too. sim-use routes touch input, hit-tests, screenshots and video to the display that hosts the app and takes its orientation from CoreDevice.

**Recipes:**
1. Check the posture: `sim-use ios fold --device <UDID>` names the active display and its orientation.
2. Fold and unfold with `sim-use ios fold closed|open --device <UDID>`; rotate with `sim-use ios rotate <orientation>` (interface names, as the `ui` header prints them). Both clear the `ui` snapshot — re-run `ui` before `tap @N`.
3. An iOS 27.1 SDK app puts its back button, trailing toolbar items, tab bar and status bar in a **vertical bar** on the cover display (and on the inner display in landscape). The outline lists it last, as `[Trailing  x>=N]` — `[Leading  x<=N]` when the cover is in landscape-right; its `@N` aliases tap as usual. The back button there has **no label**: tap it with `#BackButton`, not by the previous screen's title.
4. Explicit `-x/-y` take the numbers `ui` prints on either display; `--coordinate-space native` means the inner panel's unrotated points.
5. `record-video` and `stream-video --format h264|bgra` capture the inner display in its native portrait orientation (2008x2854), like the main display. A fold during a recording keeps the display the recording started on and prints `[i] The app moved to … while \`record-video\` ran` at the end — start a new recording after a fold.
6. In 0.16.0, `screenshot` can return a black or stale inner-display image even when the cover visibly shows normal content. This capture-selection bug is fixed in 0.16.1. Check `sim-use --version` and upgrade an affected CLI before using cover captures as visual evidence.

## System layer detection

**Symptom:** `ui` output shows unexpected content — the `App:` header names a system process like `SpringBoard` (iOS) or `com.android.systemui` (Android).

**Why:** A system alert, permission dialog, or share sheet is covering the app. The accessibility tree reflects whatever is on top.

**Recipe:**
1. Read the outline to identify the overlay (e.g. "Allow Paste", location permission, share sheet).
2. Dismiss it: tap the appropriate button (`Allow`, `Don't Allow`, `Cancel`), or `sim-use button home` to go home.
3. Re-run `ui` to confirm you're back in the app.

## Missing app controls in the outline

**Symptom:** Preflight passes with a content warning. Or `ui` succeeds, but the outline has no elements, or it shows the `[i] … recovered from other processes …` advisory (`--json`: `advisory.kind: remote_content_recovery`).

**Why:** The app exposed an empty accessibility tree. On iOS, sim-use then recovers content from other processes. This can be normal for a system picker; the advisory alone does not mean the app is broken. If nothing can be recovered, the outline stays empty.

**Recipe:**
1. Compare the outline with the visible screen. If it contains the expected controls (for example, the picker's), continue normally.
2. If visible app controls are missing on an iOS simulator, check whether app accessibility was enabled before the app launched. The current preference value alone does not establish the state at launch. See [idb's accessibility guidance](https://github.com/facebook/idb/blob/main/website/docs/idb/accessibility.mdx).
3. If needed, enable app accessibility for that simulator, then relaunch the target app and re-read `ui`:

   ```bash
   xcrun simctl spawn <UDID> defaults write com.apple.Accessibility ApplicationAccessibilityEnabled -bool true
   ```

4. If controls are still missing, inspect the app with Accessibility Inspector or VoiceOver to check what it exposes.

This setting applies to iOS simulators. Preflight only prints guidance; it does not apply the setting, relaunch the app, or restart the daemon for a content warning.

## iOS simulator: a visible control is not listed

**Symptom:** You can see a control that `ui` does not list, such as a place on a map or a link in a text.

**Why:** The app gives it only to a test client. `ui` reads that deeper tree by itself when it sees a sign of it, and then prints `Deep read: …`.

**Recipe:** Run `sim-use ui --deep-read on`. Later commands keep the value until the next `ui`. If the screen changed during the read, wait for the transition and run `ui` again. If the control is still missing, take a screenshot. Use its coordinates with `tap --point` only if they match `ui`.

## iOS: elements of another process have no place

**Symptom:** `[i] Some elements belong to another process and their place on the screen is unknown` (`--json`: `advisory.kind: remote_frames_unknown`), or a tap fails with `Matched element has no frame`.

**Why:** Another process draws a part of the screen, and sim-use could not find where.

**Recipe:** Run `sim-use screenshot --device <UDID> --json`. Use image coordinates with `tap --point` only if `data.matchesUI` is true.

## iOS: `No translation object returned`

**Symptom:** `ui` fails with `No translation object returned for simulator <UDID> for the frontmost application` on every screen, while `screenshot` and `ui --point` still work.

**Why:** The simulator's accessibility bridge (`CoreSimulatorBridge`) is stale.

**Recipe:** Right after a boot, wait a few seconds and retry first. Otherwise follow the error's hint: run `xcrun simctl spawn <UDID> launchctl stop com.apple.CoreSimulator.bridge` (launchd restarts it at once), then retry `ui`.

## iOS: paste drops text

**Symptom:** Paste errors, or a custom control does not show the expected text.

**Why:** The current implementation verifies clipboard staging and invokes native menu Paste, without requiring a connected hardware keyboard. A field must be focused and expose the edit menu; app-specific editing rules, paste prompts and concurrent clipboard writes still apply.

**Recipes:**
1. Focus the field with `tap '#<id>'`, then `paste 'text'`. Use `--replace` to overwrite all content.
2. For explicit targeting, use `paste 'text' --via-menu --target-id <field-id>` or `--target-x/--target-y`. A missing menu is an error, not a reported success.
3. Inspect the UI for paste permission prompts; approve only with user authorization. Check the resulting field, not just the command exit status.
4. A readback mismatch means the clipboard changed or staging failed. Stop other clipboard writers, including on another shared device, before retrying. Do not log unexpected clipboard contents or restore an old backup over newer external content.
5. For controls that do not support native Paste, report the capability limit. Do not substitute US-keyboard `type` for arbitrary Unicode, change keyboard/sync settings, or fall back to overwriting the host clipboard.

6. In a web page, default paste works only in an empty field. If the field has text, use `--replace` or `--via-menu`, unless its edit menu is already open.
7. `--replace` fails before Paste if Select All is unavailable and the field is not confirmed empty through accessibility. An unknown or ambiguous menu is refused too. Neither refusal is a successful paste; do not bypass it by tapping an app button with the same label.
8. If the command reports that Paste may have been sent, check the field with `sim-use ui --device <UDID>`. Do not paste again if the text is present or the result is unclear. Paste is not resent automatically.
9. For multiline or shell-sensitive text, use `printf '%s' "$TEXT" | sim-use paste --stdin` or `paste --file <path>`. The control's own rules still apply, such as single-line normalization and smart-paste spaces.
10. In `ios batch`, paste supports the default, `--replace`, `--file` and explicit menu targets, but not `--stdin`, which belongs to the batch. A failed batch is not replayed. Check the UI and the completed steps before you retry, also with `--continue-on-error`.

Clipboard sync can also overwrite the clipboard of the Mac and of other devices. sim-use serializes its own paste operations but cannot prevent other writers.

Simulator.app and Device Hub use different clipboard stacks. sim-use permits verified legacy staging only while the guest's CoreDevice ownership signal is inactive; otherwise it uses verified CoreDevice. Do not revive the old raw `simctl pbcopy` + Cmd+V workaround.

## iOS: U+FFFC icon placeholder

**Symptom:** An element's label in the outline contains a replacement character (often invisible or rendered as `￼`) before the actual text.

**Why:** iOS uses U+FFFC as an object-replacement character for inline icons. The accessibility label includes it.

**Recipe:** Use `--label-regex` with a pattern that skips the prefix: `--label-regex '.*Settings$'` or `--label-contains 'Settings'`.

## Android: paste unsupported

**Symptom:** `paste` and `android paste` report `paste_unsupported`.

**Why:** The bridge cannot reliably verify clipboard contents while another app has focus. A host refusal that says `clipboard untouched` happens before clipboard access. Older versions can overwrite the clipboard even when they report `paste_unsupported`.

**Recipe:** Focus the field and use `sim-use type --stdin --device <serial>` for Unicode, including CJK and emoji. Use `sim-use android type --clear` to replace the whole field. Neither sends a paste event.

## Android: button back unpredictability

**Symptom:** `sim-use button back` navigates somewhere unexpected.

**Why:** Android's back behavior is app-defined. It might close a dialog, pop a nav stack, minimize the app, or do nothing.

**Recipe:** Always `ui` after `button back` to confirm where you ended up. If the result is wrong, use `tap` on a visible "Close" or "Cancel" button instead.

## Tap lands but nothing happens

**Symptom:** `tap` reports success but the UI doesn't change.

**Why:** The element wasn't interactive yet (animation in progress, view still loading), or the tap did not reach the control inside a row, such as a switch.

**Recipes:**
1. For animation: add `--pre-delay 0.3` to wait before tapping, or `sleep 0.4` between commands.
2. For toggles/switches (shown as `CheckBox` in the outline): when the state does not change, read the row again and tap the switch itself with `--point` and `--duration 0.05`. One failed toggle does not show the cause.
3. For elements that appear after navigation: use `--wait-timeout 3` to poll until the element exists.
