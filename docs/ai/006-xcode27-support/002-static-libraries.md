# Use the static libraries from idb

2026-12-25

The new idb revision (`fae388fec`) splits the frameworks into archives. It
also sets macOS 15 as the default. Keep the CLI on macOS 14. Set the target
when building the libraries and check the object files in both slices. The
executable alone cannot detect an object built for a newer system: the linker
can issue a warning and still write a binary that says macOS 14.

Keep the reader in [030](../030-accessibility-tree-reader/000-plan.md). Do
not bring in a second reader or a simulator-side helper. Keep the identity
of the simulator that owns a HID connection, the display selected at the
start of capture and the service connection used for physical devices.
Change the pin and remove the temporary aliases together, so a checkout has
one complete set of libraries, patches and callers.

## Link only what the CLI uses

The `FBSimulatorAX` target supplies `AXExtractTraits`, not the reader. Its
59 names match the old mapping. The old result was a set. The new result
lists the names in bit order, with any `Unknown` last. Do not infer a change
in the screen from a change in the order of the same traits.

`SimulatorControlBootstrap` does not take the placeholder event reporter.
The three build roots are video, accessibility traits and physical devices.
The only Objective-C archive supplies an exception guard by name. Unlike the
old libraries, it does not need a force load for categories.

SwiftPM can reuse a manifest when only the list of archives changes. A build
then sees a new Swift module but links the old archives. Pass `ld` the list
from the same cache as the archives. Paths inside that list are relative to
the staged directory so a clean CI worker can use the cache at a new path.

## Session boundaries

- An HID session owns its connection and retains the simulator that opened
  it. On timeout, evict it immediately. Draining and closing the discarded
  connection must not wait on the command path for the send that timed out.
- A touch already has physical coordinates. A Resize Mode scene is on a
  virtual canvas, not the active integrated display. Pass its native panel
  to the operation instead of rotating the point a second time.
- Keep video on the initial display. Apply the top-left scene crop before
  scaling. The BGRA wire format has no row or end padding.
- The accessibility audit service owns the device socket. DTX must wake and
  join the reader before the service invalidates its descriptor. On partial
  failure, unwind the open connections from the last to the first.

## HID negotiation

`dtuhidd` is a service that starts on demand. On CoreSimulator 1174.21, a
fresh boot without Device Hub had a registered service but no process. The
old selection rule chose Indigo. idb refused its first touch. Use the loaded
CoreSimulator version, not a process list or the selected Xcode. Let idb open
the connection. Log the transport that carries input on that connection.
Never substitute Indigo if the service does not answer.

The old [short-client failure](../001-daemon-and-hid-lifecycle/001-dtuhidd-short-lived-clients.md)
was a race: the process could exit before the peer became active. The new
connection waits for a reply and a device-open delay before use. Each gesture
still drains before return. That drain is a wait, not an app acknowledgment.
Keep the daemon as the default, including commands that forward input files.

An isolated build on iPhone 17 (27.2) sent 50 taps at distinct coordinates,
50 keys and 50 Home presses from separate processes with Device Hub closed,
then repeated with it open. The stabilization delay was zero. Tap and Home
used `--no-wait`. In each run the app logged the exact 50 points in order,
100 ordered key-down and key-up events, and one transition into the background
after each Home press. This does not establish delivery on every runtime.

### Interrupted input

Never repeat a failed HID operation. Indigo collects asynchronous delivery
errors after sending a sequence. A dead port on the second key does not
undo the first. DTUHID can reconnect after losing the state of a pressed
key or contact. Stop writing on an interrupted connection and check it
again after the operation drains. Drop it on failure. A later command can
open a new session. A positive-duration tap or a `touch --down --up` must
keep the same session across the host-side delay.

To verify, use a disposable simulator and an app that logs touch-down,
touch-end, cancellation and key transitions. On iPhone 17 (iOS 27.2,
Device Hub closed), stop only the guest's `dtuhidd` after the first app
event in each case. Use a four-second interval to make the interruption
observable. Check the error and app log, then send a new tap through the
same per-device daemon.

| Command | App events before the new tap |
| --- | --- |
| `tap -x 126 -y 292 --duration 4 --no-wait` | Down, cancellation |
| `touch -x 126 -y 292 --down --up --delay 4` | Down, cancellation |
| `ios key-sequence --keycodes 4,5 --delay 4` | Key 4 down and up; no key 5 |

When the two halves of the held tap looked up separate sessions, the up
went to a new connection and the command returned success. With one
session, each of the three commands reported uncertain delivery and
exited with status 1. Each subsequent tap landed once at (185, 332).
This detects observed interruptions; it cannot prove delivery to an app.
