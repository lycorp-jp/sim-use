# Physical iOS devices (experimental)

The top-level verbs route a physical UDID automatically, but only some of them: `ui`, `tap` and `long-press` (an element or a point), `swipe`, `touch` (`--down --up` in one command, `--delay` less than 5 s), `scroll`, `gesture` (without `rotate-*`), `button home`, `key`, `key-combo`, `key-sequence`, `type`, `paste`, `keyboard-state`, `wait`, `screenshot`, `install`, `launch`, `terminate` and `app-state` (without `--reset`). **Never assume capability parity with the simulator** — every other verb or form (multi-touch, recording) rejects with the reason and the nearest alternative in the `hint`; read it instead of retrying. The `sim-use ios-device` namespace is the physical-only peer of `ios`/`android` (same verbs, plus ECID addressing and tree-tuning flags).

**Requirements:** the device must be connected by cable, paired, trusted, unlocked and in Developer Mode. Screen reads and input work with system apps too. Touches and keys also need a Mac with Apple silicon and Xcode 27.1 or later (started once, not necessarily selected). sim-use itself installs and signs no runner.

**App control:** Use a signed `.app` built for this device. Xcode determines which apps you can start and stop. If an older CLI rejects these commands, follow its `devicectl` hint. `app-state` lists running apps, not the foreground app. There is no crash tracker to reset. If `launch` returns no numbers, run `ui` to read the screen.

```bash
# Physical-device preflight — physical rows carry kind `physical`
sim-use devices

# Observe → act → verify, same loop and verbs as the simulator
sim-use ui --device <UDID>
sim-use tap @5 --device <UDID>          # prints what changed, with new numbers
sim-use tap --label "Friends" --element-type Button --device <UDID>

# One tap that confirms its result, and a wait for a late one
sim-use tap @7 --expect "Order placed" --device <UDID>
sim-use wait --label "Loading…" --absent --device <UDID>

# Scroll to an element, and use the number that is printed
sim-use scroll down --until "Privacy & Security" --device <UDID>

# For dynamic labels
sim-use tap --label-contains "Reply" --element-type Button --device <UDID>

# By stable identifier (the #id shown in ui) — positional or --id
sim-use tap '#BackButton' --device <UDID>

# Screenshot — any screen, not limited to development-signed apps
sim-use screenshot --output shot.png --device <UDID>

# Input at a point — any screen. Points, as `ui` gives them, not pixels
sim-use tap --point 200,400 --device <UDID>
sim-use long-press --point 200,400 --device <UDID>
sim-use swipe --from 100,600 --to 260,300 --duration 0.6 --device <UDID>
sim-use button home --device <UDID>
```

## Text

Check `sim-use type --help` for physical device support first. Tap the field and look for `focused` in `ui`. A search bar can hide its field: then `ui` shows no `focused`, but `type` and `paste` still find the field when the keyboard is open. Only the reader with positions supports text. Keep focus unchanged and run one input command at a time.

- `type` accepts up to 1024 printable US ASCII characters. Some non-English keyboards, such as Pinyin, insert spaces in the text. Switch to an English keyboard on the device or use `paste`. Use `paste` for Unicode. Both accept `--stdin` or `--file`.
- `paste` overwrites the device clipboard. It can sync to the Mac and other devices. Do not paste secrets. No `--replace` or menu options. On `paste_permission`, Command-V was sent: use `ui` to inspect the prompt. If authorized, `tap` Allow Paste, then read the field. **Do not send Paste again.**
- Check `data.verification` in JSON. Only `matched` confirms the insertion. Secure fields, web fields without values, a read timeout and `--no-wait` can return success without verification. If input fails after a partial send, inspect the field first. Never replay blindly.
- `key`, `key-combo` and `key-sequence` take HID codes and check nothing afterwards: read `ui`. `--duration` must be shorter than 5 s. A long sequence is sent in parts, with a pause of more than 1 s between them. On `outcome_unknown` some keys were sent: look at the screen, and do not send the sequence again.
- `keyboard-state` reports `soft` or `hidden`. Device Hub can hide the software keyboard while a field still accepts input.

## Input at a point

Use it when `ui` does not list the element. The positions of `ui` are points of the present orientation: use them directly. The points about refusals below also apply to `tap` on an element.

- **Points, not pixels.** Prefer the position from `ui`. A screenshot of a physical device has pixels. Divide its coordinates by the scale of the screen: 2 on an iPad, 3 on most iPhones. Pixel (1200, 900) on an iPhone is `--point 400,300`. Use the size of the original PNG, not that of a smaller preview.
- **Look after each input.** Read what the command prints about the screen, or take a new screenshot.
- **A refusal sends nothing.** With `--json`, `code` has the reason. `device_locked` and `device_not_wired` need a person: tell the user. `stale_orientation` (usually an iPad after fast turns): run the command from the `hint`, wait 2 seconds, and try again. `point_off_screen`: you probably gave pixels. `unsupported_host`: this Mac cannot do it; do not retry.
- **`device_service_stuck`:** the device reads nothing until its accessibility service answers again. Open the app that was in front before, with `xcrun devicectl device process launch --device <id> <bundle-id>`, and wait 10 seconds. Do not repeat the action there: that app can have an element with the same name. Open the app that you want again, run `ui`, and decide then. If this does not help, tell the user.
- **`target_not_at_point`:** a different element is at the touch point, for example a bar above the target. The message names it. Read `ui` again and handle that element first. The area around a floating bar, such as the search bar of Settings, also takes touches and is not reported: scroll the target away from the bar before you tap it.
- **No touch after a restart of the app:** when an app was ended and opened again at once, iPadOS sometimes gives it no touches. Input at a point then succeeds, but the screen does not change. Run `sim-use button home`, then run `sim-use launch <bundle-id>` without `--restart`. Check the screen before you retry.
- **`outcome_unknown` is different:** the input was possibly sent. Take a screenshot before you send it again.
- **Advisory `input_service_worn`:** the input service of the device will soon lose short taps, although the commands succeed. Do not restart the service on your own: that interrupts other programs that use it, such as Device Hub. Tell the user, show the command from the advisory, and run it only after they agree. Until then, look after each input as usual.

Rules for this experimental surface:

1. **Read the advisory of `ui`.** `device_positions_unavailable` means that this read has no positions and used the older channel, which needs a development-signed app; the message has the reason. Then take a point from a screenshot. `web_page_incomplete` means that some visible elements of a web page can be missing: compare with a screenshot before you say that an element is not there. `tap` on an element fails with the same `code` and sends nothing, because the missing element can have the same name: tap again, or use `tap --point`. `activated_without_touch` on a `tap` means that the element got an accessibility action and not a touch: look if the app reacted. On iOS 27.2.1, a web page that was scrolled is reported 0.7 to 1.5 points too low: tap near the middle of an element, not at its edge.
2. **Prefer `@N` from the last output.** It is the fastest form, and it is refused when the element is gone or is a different one now, or when the app started again. The `#id` shown in the outline (positional `#<id>` or `--id`) also works without a new `ui`, and is the best choice when a label is dynamic. Or use a label, with `--element-type` or `--frame` to disambiguate. The navigation-bar back button appears as a normal `Button "<previous screen title>" #BackButton`; go back by tapping `#BackButton` (or the shown label) like any other element — no special "back" verb.
3. **Always verify.** A successful tap means that the touch was sent. The lines below it tell what changed on the screen; use them instead of another `ui`. Two results need more:
   - *"not known to be settled"* or *"not settled"*: the watch ended after 3 s. Use `sim-use wait` for the element that you expect, then `ui`.
   - *"the screen has a web page"*: the changes are not compared and the numbers are not updated. Run `sim-use ui` before you use a number. On a very long page add `--no-wait` to the action, because the watch costs 3 s and tells nothing.
4. **Respect the capability rejections.** A `not supported on physical iOS devices` error is a statement about the channel, not a transient failure — follow its hint (usually `ui` + `tap '#<id>' / --label`) instead of retrying or substituting a lookalike form. `--json` works on every verb with the standard `{ok, data}` envelope; physical results carry `"kind":"physical"`.
5. **Budget seconds, not milliseconds.** A read takes about 1 s, and more for a web page with hundreds of elements. Do not poll with `ui`: use `wait`, `--wait-timeout` or `--expect`. One step of `scroll` takes about 4.5 s, and a search ends after six scrolls or 45 s: give `--max-scrolls` and `--timeout` for a longer list.

`ui` fails with `nothing_to_read` when the app in front gives no elements. That can be the Home Screen of an iPad, or a page that still loads. Take a screenshot, then wait and read again, or use `tap --point`.

If `tap` prints success for a missing/ambiguous label, treat it as a sim-use bug; the command is expected to fail loudly instead.
