# 030 — Read the iOS Simulator screen with requests of our own: Plan

| | |
| --- | --- |
| **Status** | Implemented, see the [action log](001-action.md) |
| **Anchor date** | 2026-12-25 |
| **Primary PRs** | (fill in on merge) |
| **Related** | Replaces the fixes of [021](../021-platform-element-store/000-investigation.md) and [024](../024-tree-cycles/000-investigation.md); [010 display-routing](../010-display-routing/000-plan.md), [020 tap-activation-point](../020-tap-activation-point/000-investigation.md), [023 deep-read](../023-deep-read/000-design.md) |

## Background

`ui` reads the screen of a simulator with idb. idb gives each request to
Apple's translation framework (`AccessibilityPlatformTranslation`), which makes
a Mac element for each element of the app, and idb asks the Mac element for its
values. sim-use had five patches for this code in idb, and it replaced a method
of the framework to give each read its own Mac elements (021).

The current idb has another reader. It gives less than sim-use needs and has
other defaults, so an update of idb would need more patches than before.

The Mac elements are not necessary. The simulator answers a request that is
sent directly to `SimDevice`, and one request can ask for all values of an
element.

## Goals

- The output of `ui` does not change: each field of the text and of `--json`.
- sim-use does not need a patch for the reader of idb, so an update of idb does
  not change how sim-use reads the screen.
- Fewer requests for each read.

Not a goal: a change to the steps after the tree, such as the hit-tests that
find missing elements (`CollapsedChildrenRecovery`), the orientation or the deep
read. They get the same dictionaries as before.

## Approach

- `TranslatorClient` sends the requests. It knows the numbers of the attributes
  and nothing of idb.
- `AccessibilityTreeReader` makes the dictionaries: a tree, one element, and the
  elements of other processes that a grid of hit-tests finds.
- `LegacyAccessibilityBridge` keeps its three functions, now with these two
  types.
- `AccessibilityRead` makes a read fail when a request gets no answer.

idb still finds and repairs a stale accessibility bridge after a crash of
SpringBoard. When there is no frontmost application, or it has no frame, sim-use
calls idb for that and reads one time more.

## Decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| A reader in sim-use | Patch the new reader of idb | It gives less than sim-use needs, so the patch would be large, and each update of idb could break it. |
| | Use the new reader without patches | The output changes: other roles, no remote content, no activation points. |
| Install it on the pinned idb first | Together with the update of idb | A difference in the output then has one possible cause. |
| A request without an answer fails the read | Go on without the values, as idb does | See below. |
| A read stops at the first request without an answer | Let each step decide | Many steps go on after an error, because a point without an element is an error too. They would hide the problem, and each later request would wait 5 seconds again. |
| Keep the tables of roles and subroles in sim-use | Ask the framework | The framework has them only in the Mac elements. A check of all numbers against the framework found no difference. |

## Change of behavior: a request without an answer

idb waits 5 seconds for each request. After that it goes on as if the element
had no values. So the output had fewer elements or empty fields, with no sign
that something was missing, and each later request could wait 5 seconds more.

Now a read waits 5 seconds one time for a request without an answer, sends no more
requests, and the command fails:

```
Error: The accessibility service of the simulator did not answer in 5 seconds. The read of <UDID> stopped.
Hint: The app or the simulator can be busy. Run the command again one time.
```

An action that was already sent does not fail: it reports that the screen after
it is not known (019).

This rule is for the result of a read. An action that needs the orientation
before it, such as a tap at a point, keeps what it did: without an answer it
uses the orientation from CoreDevice, or it goes on with a warning. It only
waits one time now (`AccessibilityRead.waitingOnce`). Before, the check of the
last `ui` and the read of the tree each waited.

The 5 seconds are not a limit for the whole read. A slow request that gets an
answer is not a failure, and a read of a slow simulator can take longer.

A late answer cannot become the answer of another request. Each request has its
own completion and its own variable for the answer, and nobody reads that
variable after the time is over.

## Verification

- Each scene of the [UI baseline](../016-ui-baseline/000-plan.md) on an iPhone,
  an iPad and an iPhone Duo: read with the old build, the new one and the old one
  again, and compare each field of the compact and the full `--json`.
- What the scenes do not have: Control Center (a cycle), a system file picker
  (remote content), Settings rows with a switch (activation points), a crash of
  SpringBoard, the steps of 021 in the daemon, and a service that does not answer.
- Compare the conversion with the answers of the framework for all numbers of
  roles and subroles, with and without remote content.
- The frameworks build without the five patches.
- Count the requests of both builds.
