# 021 — The daemon reports the role that an element had before: Investigation

| | |
| --- | --- |
| **Status** | Superseded by [030-accessibility-tree-reader](../030-accessibility-tree-reader/000-plan.md): sim-use makes no platform elements now, so there is nothing to keep |
| **Anchor date** | 2026-12-24 |
| **Primary PRs** | (fill in on merge) |
| **Related** | [001 daemon](../001-daemon-and-hid-lifecycle/000-design.md) |

## Reproduction

A web page has an element with `role="button"` and one with
`role="checkbox"`. After some seconds a script gives them the roles `link` and
`button`:

```html
<!doctype html><meta name=viewport content="width=device-width"><title>Role</title>
<div id=a role="button" style="margin:40px;padding:20px">Alpha item</div>
<div id=b role="checkbox" aria-checked="false" style="margin:40px;padding:20px">Beta item</div>
<script>setTimeout(() => {
  a.setAttribute('role', 'link'); b.setAttribute('role', 'button'); b.removeAttribute('aria-checked')
}, 15000)</script>
```

```bash
python3 -m http.server 8794   # in the folder with the page, saved as r.html
sim-use daemon stop --device $UDID
xcrun simctl openurl $UDID http://localhost:8794/r.html
sleep 6;  sim-use ui --device $UDID                        # Button, CheckBox
sleep 13; sim-use ui --device $UDID                        # after the change
SIM_USE_NO_DAEMON=1 sim-use ui --device $UDID              # after the change, new process
```

The result is the same on iOS 26.5 and iOS 27.2:

| Read after the change | First element | Second element |
| --- | --- | --- |
| daemon (`main` at `d54b5bc`) | Button | CheckBox |
| new process (`SIM_USE_NO_DAEMON=1`) | Link | Button |

The daemon gives the old roles until it stops. Labels and frames are correct.
The same happened in Reminders on iOS 27.2: a title that the app changed from
text to a heading stayed `StaticText` in the daemon.

## Root cause

Apple's translation framework (`AccessibilityPlatformTranslation`) makes one
object for each element of the app, `AXPMacPlatformElement`, and the
translator keeps all of them in a dictionary, `fakeElementCache`. The
translator is a singleton of the process and the key is the element id only.
A later read of the same element gets the same object, and the object keeps the
role that it read first (`_cacheResultSelectively:attribute:`). It asks the app
again for the other attributes.

A process that reads one time does not have the problem. The daemon reads many
times, so it has it for each element that changes its role and keeps its id.
The dictionary also keeps the elements of each screen that the daemon ever
read.

## Decision

Each read of the screen gets its own dictionary (`PlatformElementStore`). The
framework always asks the translator for the dictionary, so sim-use replaces
that getter, and during a read the getter returns the dictionary of the read.

- A read of the screen is one `AccessibilityFetcher.fetchAccessibilityInfo`:
  the tree and the hit-tests that complete it. They share one dictionary.
- A read outside of it, such as the hit-test that verifies a tap, gets its own
  dictionary in `LegacyAccessibilityBridge`, which all reads go through.
- When this macOS has no such class or method, reads share elements as before.
- The dictionary belongs to the task of the read, not to the process, so two
  reads that overlap do not get each other's elements.

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| One dictionary for each read of the screen | One for each tree or hit-test | A hit-test then asks again for the role of an element that the tree has: 824 requests for a read and not 744. |
| | One for each command | `wait`, and an action that waits until the screen stops changing, read more than one time in a command, and an element can change its role between two of them. |
| | Empty the shared dictionary before each read | A read that overlaps with another one would lose its elements or get those of the other read. |
| | A translator for each read | Elements always ask the singleton for their children, so a second translator changes nothing. |
| Replace the getter in sim-use | Patch idb | idb does not use the dictionary; the framework does. |

**This does not make reads on two threads safe.** AppKit and the framework have
other process-wide caches without a lock. An experiment that read two trees at
the same time crashed in 5 of 120 new processes, in
`NSAccessibilityIsSelectorUsingBaseImplementation`.

## Verification

**The fix.** The steps of [Reproduction](#reproduction) on iOS 26.5 and iOS
27.2: the daemon gives Link and Button after the change, as a new process does.

**The same entries.** `main` and this change, release builds, iOS 26.5, 8 pages
of system apps, 4 reads for each page and build in the daemon, in both orders:
all 128 reads gave the role, label and frame of the entries that `main` gave.
So did 12 reads in new processes on 3 of the pages. Labels that start with a
time were left out of the comparison.

**Cost.** The daemon must ask again for what the shared dictionary kept of
each element, as a new process does. Requests to the simulator for a read, average of 6 pages, from one
build with a temporary counter and a switch for the shared dictionary:

| | shared (`main`) | This change |
| --- | --- | --- |
| daemon | 692 | 744 |
| new process | 744 | 744 |

A `ui` command in the daemon took 633 ms on `main` and 646 ms with this change
(average of the 8 pages, load of the computer 5 to 6). In the other order it
took 818 ms and 898 ms, but other work ran at the same time (load 5 to 20), so
these times show no more than the direction.

These counts are from a build that asked for each attribute alone. Now one
request has all attributes of an element, the role too, and the framework makes
one more request for each new element (`2:66`). That one does not ask for the
role: `_isRemoteElement` asks whether the element belongs to a remote process.

**Unit tests.** `PlatformElementStoreTests` checks that a read does not see the
elements of another read, also when the two overlap, that a hit-test inside a
read does, and that the framework gets its own dictionary again after the read.
