# Physical iOS devices (experimental)

The top-level verbs route a physical UDID automatically, but only some of them: `ui`, `tap` (`#<id>` / `--id` / `--label` / `--label-contains` / `--element-type`, or a point), `long-press`, `swipe`, `button home` and `screenshot`. **Never assume capability parity with the simulator** — every other verb or form (`@N`/`#N` aliases, scroll/gesture/multi-touch, type/paste, recording, `--value`/`--label-regex`/`--frame`/`--wait-timeout`) rejects with the reason and the nearest alternative in the `hint`; read it instead of retrying. The `sim-use ios-device` namespace is the physical-only peer of `ios`/`android` (same verbs, plus ECID addressing and tree-tuning flags).

**Requirements:** the device must be connected by cable, paired, trusted, unlocked and in Developer Mode. `ui`, `screenshot` and input at a point work with every app, system apps included. **Only `tap` on an element** also needs a foreground app that is development-signed with `get-task-allow=true` (a Release-configuration binary installed with a Development profile is supported). In Distribution/Ad Hoc, TestFlight, App Store and system apps, do not retry it: take the position from `ui` and use `tap --point`. sim-use itself installs and signs no runner.

```bash
# Physical-device preflight — physical rows carry kind `physical`
sim-use devices

# Observe → act → verify, same loop and verbs as the simulator
sim-use ui --device <UDID>
sim-use tap --label "Friends" --element-type Button --device <UDID>
sim-use ui --device <UDID>

# For dynamic labels
sim-use tap --label-contains "Reply" --element-type Button --device <UDID>

# In an app that is not development-signed: the position from `ui --json`
sim-use ui --json --no-raw --device <UDID>      # entries[].touch is the point to tap
sim-use tap --point 200,400 --device <UDID>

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

## Input at a point

Use it when the app is not development-signed, or when `ui` does not list the element. The positions of `ui` are points of the present orientation: use them directly. Input needs a Mac with Apple silicon, Xcode 27.1 or later (started once, not necessarily selected), a cable, and an unlocked device.

- **Points, not pixels.** Prefer the position from `ui`. A screenshot of a physical device has pixels. Divide its coordinates by the scale of the screen: 2 on an iPad, 3 on most iPhones. Pixel (1200, 900) on an iPhone is `--point 400,300`. Use the size of the original PNG, not that of a smaller preview.
- **Look after each input.** Take a new screenshot. A tap takes about 2 s.
- **A refusal sends nothing.** With `--json`, `code` has the reason. `device_locked` and `device_not_wired` need a person: tell the user. `stale_orientation` (iPad): ask the user to turn it by 90 degrees and back. `point_off_screen`: you probably gave pixels. `unsupported_host`: this Mac cannot do it; do not retry.
- **`outcome_unknown` is different:** the input was possibly sent. Take a screenshot before you send it again.
- **Advisory `input_service_worn`:** the input service of the device will soon lose short taps, although the commands succeed. Do not restart the service on your own: that interrupts other programs that use it, such as Device Hub. Tell the user, show the command from the advisory, and run it only after they agree. Until then, look after each input as usual.

Rules for this experimental surface:

1. **Read the advisory of `ui`.** `device_positions_unavailable` means that this read has no positions and used the older channel, which needs a development-signed app; the message has the reason. Then take a point from a screenshot. `web_page_incomplete` means that some visible elements of a web page can be missing: compare with a screenshot before you say that an element is not there. On iOS 27.2.1, a web page that was scrolled is reported 0.7 to 1.5 points too low: tap near the middle of an element, not at its edge.
2. **Tap by `#id` or label, not `@N`.** `ui` shows `@N` numbers, but `tap` on a device cannot use them. Use the `#id` shown in the outline (positional `#<id>` or `--id`) — it is stable and the best choice when a label is dynamic — or `--label` / `--label-contains`, with `--element-type` to disambiguate. The navigation-bar back button appears as a normal `Button "<previous screen title>" #BackButton`; go back by tapping `#BackButton` (or the shown label) like any other element — no special "back" verb.
3. **Always verify.** Activate is fire-and-forget. Re-run `sim-use ui` and confirm the expected state before continuing.
4. **Respect the capability rejections.** A `not supported on physical iOS devices` error is a statement about the channel, not a transient failure — follow its hint (usually `ui` + `tap '#<id>' / --label`) instead of retrying or substituting a lookalike form. `--json` works on every verb with the standard `{ok, data}` envelope; physical results carry `"kind":"physical"`.
5. **Budget seconds, not milliseconds.** A read takes about 1 s, and more for a web page with hundreds of elements; do not poll in a tight loop.

If `ui` succeeds with zero elements or `tap` prints success for a missing/ambiguous label, treat it as a sim-use bug; the command is expected to fail loudly instead.
