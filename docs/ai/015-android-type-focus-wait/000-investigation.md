# 015 — Android type after a tap: Investigation

| | |
| --- | --- |
| **Status** | Implemented; merge pending |
| **Anchor date** | 2026-12-22 |
| **Primary PRs** | (fill in when opened) |
| **Related** | [013-type-stdin](../013-type-stdin/000-plan.md) |

## Background

On an Android emulator, `sim-use type` sent right after a `sim-use tap` that
opens a screen failed with `Bridge error (no_focused_input): unknown`. The
same `type` a few seconds later succeeded. The first report came from a busy
host, so host load was the suspect.

## Reproduction

Android 16 (API 36) emulator, Pixel 8 profile, software rendering, Settings
home screen:

```bash
sim-use ui --device emulator-5554
sim-use tap --label "Search Settings" --device emulator-5554
sim-use type "wifi" --device emulator-5554   # fails
```

## Evidence

All runs used a build of `upstream/main` at `dfb1142` unless noted.

- Before the fix, the `type` failed in 6 of 6 runs with a 1-minute load
  average near 30, and in 7 of 7 runs with a load average above 170. Each
  failure returned in 0.1 to 0.3 s.
- A loop that repeated the same `type` every 0.2 s first succeeded 2.6 to
  3.8 s after the tap under heavy load, and 1.2 to 2.2 s with a plain retry
  on a quiet host.
- With the bridge changed to report the two failure causes apart, 7 of 8 runs
  ended in `input_rejected`: the search field already had input focus and
  advertised `ACTION_SET_TEXT`, but refused it. The refusal lasted about
  0.3 s.
- With the final fix, 10 of 10 runs succeeded in 1.2 to 1.6 s and the field
  read back exactly the typed text. Top-level `type` appends, so a write that
  had been applied twice would show as doubled text.

## Hypotheses

| Hypothesis | Result |
| --- | --- |
| Host load delays the app so much that focus never arrives | Ruled out. The failure is as frequent on a quiet host; load only lengthens the wait. |
| `type` reaches the bridge before any node has input focus | Confirmed for the first part of the window (`no_focused_input`). |
| Once a text field has focus, `ACTION_SET_TEXT` works | Ruled out. A field that has just taken focus refuses the action for a few hundred milliseconds. |

## Root cause

`InputHandler.inputText` returned `false` both when no node had input focus
and when the focused node refused `ACTION_SET_TEXT`. `ActionRouter` mapped
both to `no_focused_input`, and the CLI failed on the first answer. A tap
returns before the tapped field is ready, so a `type` that follows at once
always lands in that window.

## Decision

- The bridge reports the two causes apart on `/keyboard/input`:
  `no_focused_input` when nothing that takes text has input focus (the bridge
  touches no node), and the new `input_rejected` when a focused text field
  refused `ACTION_SET_TEXT`. A focused node that is neither editable nor
  advertises `ACTION_SET_TEXT` counts as no focused input and is not touched.
- `AndroidTypeCommand.waitingForFocusedInput` retries both codes every 0.2 s
  for up to 5 s, on a monotonic clock, and starts no attempt after the
  deadline. Other errors are not retried.
- When the window ends, the error says what to do instead of `unknown`.

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Retry `input_rejected` too | Retry only `no_focused_input`; poll the tree for focus and write once | Device runs show the field refuses the action after it has focus, so both other options still fail most runs. A refusal means the bridge got no confirmation that the action ran; the read-back check found no doubled text in 10 runs. `AccessibilityInteractionClient` also returns false when its own 5 s wait for the app times out; that wait uses up the retry window, so such a request is not sent again. Timeouts and transport errors are not retried. |
| New error code without a `PROTOCOL_VERSION` bump | Bump the protocol | The change only splits one 400 answer in two. An older CLI shows the new code as a generic bridge error, as it did for the old one. |
| Wait in the Swift client | Wait inside the bridge request | Keeps the bridge request short and the budget in one place. Through the daemon the wait runs in the daemon, and later commands for that device queue behind it for at most the window. |
| Bridge APK version 26 / `0.16.2` | Leave 25 / `0.16.1` | AGENTS.md: bump on any APK change. The protocol version stays, see above. |
| `paste` unchanged | Same wait for `paste` | `/paste` writes the clipboard before it looks for focus, so a retry is not free of side effects. Left for a separate change. |

## Verification plan

- `swift test`: `AndroidTypeFocusWaitTests` (retry codes, deadline, clipped
  sleep, no attempt after the deadline).
- `bridge/gradlew testDebugUnitTest`: `ActionRouterInputTest` (the three
  outcomes, and that a non-text node is not touched).
- Live: the reproduction above, 10 runs, with a read-back of the field; then
  `type` on the launcher, which fails after 5 s with the new message.

## Amendments
