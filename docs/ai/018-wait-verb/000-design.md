# 018 — `wait`: Design

| | |
| --- | --- |
| **Status** | Implemented; merge pending |
| **Anchor date** | 2026-12-23 |
| **Primary PRs** | (this PR) |
| **Related** | [012-android-bridge-discovery](../012-android-bridge-discovery/), [015-android-type-focus-wait](../015-android-type-focus-wait/000-investigation.md), [016-ui-baseline](../016-ui-baseline/000-plan.md) |

## Problem

An agent that acts and then reads the screen has no way to wait for the
result. iOS `tap --wait-timeout` waits for one element before a tap; Android
has nothing, and the skill tells agents to `sleep`.

Measured on 2026-12-23 with `main` at `da43c09`:

- Android 16 emulator, Settings: `tap --label "Network & internet"` returned
  in 0.12 s. A `ui` sent right after it (0.11 s) printed the old Settings
  screen with no warning. A `ui` two seconds later printed the new page.
- The same pattern on the iOS Simulator read the new page in 3 of 3 runs,
  but only because `tap` and `ui` together take about 1.4 s there, which is
  longer than the push animation.
- A WebView on Android: in 4 of 5 app launches the first read had the native
  controls and not the web controls; a read 100 ms later had both.

Other tools wait in different ways: agent-device polls until the tree is
quiet, apksim waits up to 2.5 s for 150 ms without a change, Maestro compares
two screenshots on iOS, mobilecli asks XCTest for run-loop idle. AXe returns a
new screen after a tap without waiting, and in our runs that screen was the
middle of the transition.

## Decision

A new verb, `wait`, at the top level and under `ios` and `android`. It only
reads. It can wait for three things, and a selector can be combined with
`--stable`:

| Wait for | Flags |
| --- | --- |
| An element appears | `--id`, `--label`, `--label-contains`, `--label-regex`, `--value`, narrowed by `--element-type` |
| An element goes away | the same, with `--absent` |
| The screen stops changing | `--stable`, with `--quiet <seconds>` |

`--timeout` defaults to 5 s and `--poll-interval` to 0.25 s. Success prints
one line and exits 0. A timeout is an error that names the last app, the
number of elements, the number of reads, and says that nothing was sent.

### What it matches

The selectors match the entries that `ui` prints, on both platforms, through
one matcher in `SimUseCore` (`WaitSelector`). An agent waits for a name it
has seen in the outline, or expects to see there. Several matches count as
present, because `wait` answers whether something is on screen and not which
element to tap.

This is not the resolver that `tap` uses. `tap` on iOS resolves against the
accessibility tree and narrows several matches to the one that can be
tapped. Sharing that code would make `wait` fail on an ambiguous label,
which is the wrong answer to "is it there yet".

### What stable means

Two reads show the same screen when the entries are equal in role, label,
value, frame, states and identifiers, in the same order. The `@N` numbers are
not compared. The screen is stable when a read equals the read before it and
at least `--quiet` seconds lie between the first of the equal reads and the
last. One read never proves it.

The default quiet time is 0.5 s on iOS and 0.3 s on Android. On iOS a push or
a sheet has its final frames in the accessibility tree from the first frame
of the animation, so two equal reads alone are not enough: the tree can be
unchanged while the animation still runs and UIKit drops touches. System
transitions run for 0.3 to 0.5 s, so half a second without a change covers
them. On Android a read takes about 0.1 s and the tree follows the
animation, so 0.3 s is enough to see two equal reads after it ends.

### What it does not touch

`wait` does not write the alias cache. The `@N` numbers of the caller's last
`ui` stay valid across a wait. On Android this needed a `writeCache`
parameter on `AndroidDeviceController.describeUI`; on iOS the command calls
the fetcher and the outline formatter directly.

The bridge and its protocol version do not change. The service already
receives window-change events and drops them; using them would need a new
endpoint and an APK that old CLIs cannot talk to. Polling from the host works
with every installed bridge.

## Alternatives not taken

- **Wait inside every action and return the changes.** This is the next
  step and it builds on this verb. It changes what `tap` prints, so it is a
  separate change.
- **Accessibility events in the bridge for Android.** Events are throttled
  to 100 ms and a pure draw animation sends none, so they are not a stronger
  signal than two equal trees, and they cost a protocol bump.
- **Screenshot comparison on iOS.** It would see animations that the tree
  does not show. It needs a frame source in the daemon and a tolerance for
  the clock and cursors. The quiet time covers system transitions without
  it; custom long animations remain a known limit.
- **Extend `--wait-timeout` to Android.** It would cover only "an element
  appears before a tap", not "goes away" or "stable", and not reads.

## Known limits

- `--stable` cannot know that a change is still to come. On the Android
  emulator, `wait --stable` right after a tap on a text field returned
  before the keyboard started to appear: the tree was unchanged for 0.3 s
  first. After an action with a known result the caller must wait for that
  result (an element appears or goes away). The help text says so.
- A screen with a running animation, a video or a counter never becomes
  stable. The error says so and suggests waiting for an element.
- The status bar clock changes once a minute; a wait that crosses the minute
  takes one more quiet period.
- An iOS read takes about 0.7 s, so `--stable` takes at least two reads,
  about 1.5 s.
- A success can be reported slightly after `--timeout`: the deadline is
  checked before each sleep, not during a read.
- Physical iOS devices are refused, like the other verbs that need more than
  the audit channel.

## Tests

- `Tests/SimUseCoreTests/WaitEngineTests.swift`: the matcher and the loop on
  a fake clock (appears late, times out, absent, stable after movement, never
  stable, selector then stable, invalid requests).
- `Tests/WaitTests.swift` (iOS E2E): the delayed element of the Playground's
  batch screen, a timeout, absent, stable, and the alias cache staying
  byte-identical.
- `Tests/AndroidWaitTests.swift` (Android E2E): by resource id, a timeout,
  absent, stable, and an element of the new screen after a tap that opens it.
