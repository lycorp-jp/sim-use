# 002 — Actions on a physical device that see their result

| | |
| --- | --- |
| **Status** | Implemented. That an action waits by default is provisional, see [the default](#the-default). |
| **Anchor date** | 2026-12-28 |
| **Related** | [000](000-plan.md), [001](001-web-pages.md) |

## Goal

An agent uses a device in the same loop as a simulator: read the screen, tap
`@N`, see what changed. Until now `ui` printed numbers that `tap` refused, and
each action needed another `ui`.

## Numbers of the last read

`ui` stores its outline in the same alias table as the other platforms. A device
does not name the app in front, so the table has the process of the app and no
package.

`tap @N` and `long-press @N` do not trust the stored place:

1. Ask the device which element is at the stored centre. When it is the same
   element at the same place, and a tap goes to its centre, send the touch to the
   point that was asked. This takes two requests.
2. Otherwise read the screen, find the element with `AliasVerification`, and ask
   who is at its present touch point. This is also the way for an element of a web
   page, and for a row with a switch, whose touch point is not the centre.

`AliasVerification` is the code of the simulator. It refuses an element that is
gone, that has another name, or that is one of some equal ones on a changed
screen. It also refuses each number after the app started again, because the
process is a different one.

## Waiting and the expected result

`wait`, `--wait-timeout` and `--expect` use the engine of the other platforms,
with two additions:

- **A read that stops is tried again** until the end of the wait. An app that
  starts or a page that changes can close the connection. A locked device or an
  uncertain orientation is an error at once.
- **An incomplete web page proves nothing about an element that is not in the
  read.** `--absent` and `--expect-gone` go on, and at the end the message says
  that the element can still be there.

`Screen` keeps the state of the device (lock, orientation) for one command, and
reads it again when a different process comes to the front, such as the lock
screen.

## The watch after an action

The simulator reads the complete screen again and again. Here one complete read is
expensive, and its time depends on the attributes that it asks for. iPad Pro
(iPadOS 26.7.4), long article of Wikipedia, 145 listed elements:

| Read | Time |
| --- | --- |
| Children, frame, label, value, traits | 0.7 to 1.3 s |
| All attributes of the outline | 1.5 to 4.7 s |
| All attributes, and the correction of [001](001-web-pages.md) | 14 to 17 s, or no answer |

The correction needs the list of all elements of the page. The device takes 13 to
26 s to make that list for this page, which has 7,156 elements.

So the watch has two kinds of reads:

- **`movement`** asks only for the first group and gives one digest. It tells
  whether the screen moves.
- **A complete read** at the end, when nothing moves. It gives the changes and the
  new numbers. It has the same digest as a `movement` of the same screen.

A screen with a web page gets no complete read. The command says that the screen
came to rest, that the changes are not known, and that the numbers were not
updated. With `--expect` each read is complete, because a fast one proves nothing.

Each read has its own session. After 0.75 s in one session the device starts to
send the whole tree by itself: on a dense screen the second read in one session
took 5 s, and in a new session 0.6 s.

### The limit

The watch ends 3 s after the action. The limit is the same point in time for each
step: the state of the device, also when a different app comes to the front, the
connection, and a read that has started. A session that is open at that time gets its
normal end, so the device does not go on with its work for it. The device has 0.3 s
for this, and not the usual 2 s. The command succeeds with `not_settled`, says that a
read had not ended, and keeps the numbers of the last read. With `--expect` the limit
is 3 s after the time for the expected result.

### The default

An action waits unless the caller gives `--no-wait`, as on the other platforms.
`PhysicalActionSettle.isDefault` is the only place that decides this. The costs are
in [Measurements](#measurements).

## Measurements

Release build, iPad Pro 11 (iPadOS 26.7.4, cable), 2026-12-28. Median of 5 or 6
for the keypad, of 4 for the dense screen.

| Command | Keypad, 20 elements | 91 elements |
| --- | --- | --- |
| `ui` | 0.72 s | 1.1 s, and 2.1 s directly after a tap |
| `tap @N --no-wait` | 2.17 s | 2.4 s |
| `tap @N` | 3.54 s | 5.0 s |
| `tap --label --no-wait`, dense: `#<id>` | 2.48 s | 3.7 s |
| `tap --label` before this change, which does not watch | 3.68 s | |
| `tap -x -y --no-wait` | 1.73 s | |

- The watch adds 1.4 s on the keypad and 2.6 s on the dense screen, where it
  sometimes ends at its limit.
- On the article of Wikipedia it always ended at the limit, so the action took
  5.2 s and not 2.0 s. A stopped read did not make the next command slower: after a
  swipe of 300 points, `wait --stable` took 10.4 to 11.6 s, and 11.0 to 13.4 s after
  the same swipe with `--no-wait`.

### Where the time of `tap @N --no-wait` goes

| Part | Seconds |
| --- | --- |
| Read the state of the device | 0.3 |
| Connect, and ask which element is at the point | 0.1 |
| Send the touch, see [067](../067-device-input-helper/003-resident-helper.md) | 1.7 |

The last part is fixed work of the input path: it checks the state again (0.35),
opens the channel (0.4), waits until the device is ready (0.4), and makes sure that
the touch arrived (0.5). To be faster, idb must keep its channel.

### The directory of the services stops the device

At first the same tap took 3.1 s. The first part of an input, the check of the lock
state and the connection, took 1.2 s instead of 0.35 s when a read came before it.
The cause is the directory of the services, which a read opened to find the port of
its service. For about 1.2 s after that, no `devicectl` query gets its answer:

| What a process did just before `devicectl device info details` | Time of the query |
| --- | --- |
| Nothing, or three other queries | 0.2 to 0.3 s |
| Opened the directory, then ended | 1.2 s |
| The same, and waited 1.2 s | 0.3 s |
| Connected to the service at its known port, and asked for the front app | 0.18 s |

So `TranslatorService` keeps the port in `~/.sim-use/<udid>/position-service.json`,
together with the address of the tunnel. Each new tunnel has another address, for
example after the cable was removed or the device started again. The directory is
opened again when the address is different, when the port refuses the connection, or
when the service at the port closes it without an answer. All of that happens before
the screen is read, thus before an input.

## Limits

- On a very long web page the watch usually ends at its limit.
- The device can close a connection during a read. A command tries again in the time
  that it has.
- **The service of the device can stop to answer**, see below.

## The service of the device can stop to answer

This is a fault of iOS (iPadOS 26.7.4). A command that must read the screen first then
fails with `device_service_stuck`, and an action of this type sends nothing. An action
that needs no read before its input, such as `tap --point` or `button home`, is sent,
and only its result is not known. The fault is not new with this change:

| What ran on the iPad | Before this change (#327) | With this change |
| --- | --- | --- |
| The device tests for reads and then for `tap`: `ui` of Settings, and directly after it a different app | 1 of 1 run | 2 of 3 runs |
| `ui`, `button home`, and `ui` after 12 s: Settings, and a page with 400 buttons | 0 of 20 | 0 of 20 |
| `ui`, a tap that opens Settings, and `ui` after 12 s | 0 of 10 | 0 of 10 |
| `ui` of a long article of Wikipedia, Settings in front, and `ui` after 20 s | 0 of 2, but the service crashed each time | not measured |

**Cause.** 0.75 s after a session starts, the service (`axauditd`) starts to read the
whole tree of the app by itself. The end of the session does not stop this. In the
framework of iOS 26.5, `clientNeedsAccessibility:` with `false` only drops the object
that wants the tree; only the start of the next session stops the work. So the service
can still ask an app for its elements after a different app came to the front:

- iOS suspended the app: the request gets no answer and has no time limit. A stack of
  the stuck service has its main thread in
  `axTreeDumpGenerateNextSetOfElementAttrsOnMainThread`, in `mach_msg`. All later
  sessions wait for this thread.
- The app ended: the service crashes, and iOS starts it again. A command does not
  notice this. After many crashes in a few minutes, iOS waits some minutes before it
  starts the service again.

**Recovery.** When the suspended app comes to the front again, the service gets its
answer and goes on at once: this helped each of the 2 times that it was tried.
`SIGKILL` for the service also helps. The message says "10 seconds" to leave time for
the rest of the tree. It also says to go back and look at `ui` before an action is
repeated: the other app can have an element with the same name.

**What does not help.** One more `true` before the `false` stops the work, but it also
starts the 0.75 s again. sim-use does not stop the service by itself, because other
programs can use it. The device test that reads Settings waits 5 s before it opens a
different app.

## Decisions

| Decision | Reason |
| --- | --- |
| The process, not the name, is the identity of the app. | The service gives no bundle identifier, and `devicectl` needs 0.3 s more for each command. |
| The port of the service is kept, not the connection. | A command is one process. A resident reader is a larger change, and saves only the first two parts, 0.4 s. |
| No number for a changed web page. | The fast list has other elements than the corrected one, so a comparison shows differences that do not exist. |
| Settle and the numbers fail with the older read. | It has no positions. |
