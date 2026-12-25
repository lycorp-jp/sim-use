# 024 — `ui` crashes while Control Center is open: Investigation

| | |
| --- | --- |
| **Status** | Superseded by [030-accessibility-tree-reader](../030-accessibility-tree-reader/000-plan.md): the rule is the same, now in `AccessibilityTreeReader` and by the id of the element; the idb patch is gone |
| **Anchor date** | 2026-12-24 |
| **Primary PRs** | (fill in on merge) |
| **Related** | #160 |

## Reproduction

An iPhone simulator with a Dynamic Island, iOS 26.5 or iOS 27.2:

```bash
sim-use swipe --start-x 370 --start-y 2 --end-x 370 --end-y 500 --duration 0.4 --device $UDID
sim-use ui --device $UDID   # Daemon closed the connection without sending a response
```

Each `ui` fails until Control Center closes. The swipe reports the same error,
because it reads the screen after the gesture, but the gesture arrives.

## Root cause

While Control Center is open, the Dynamic Island element ("Dynamic Island,
Empty") has one child: itself. idb reads a tree with a recursive function that
does not look for cycles, so it reads this element until the stack is full. In
the debugger the function was on the stack 2355 times at the crash, each time
for the same object.

#160 describes a stack of 37 frames and concludes that the stack of the thread
is too small. The crash report most likely left out the repeated frames. A
larger stack would only delay the crash.

## Decision

The walk keeps the elements between the root and the current element, and skips
a child that is one of them (`FBAXTreePath`, in `patches/idb/tree-cycles.patch`).
The element itself stays in the tree one time, and so do its other children.
This also ends a longer cycle, such as A, B, A.

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Compare with the elements above | Compare with all elements read before | An element that two parents share is not a cycle, and both places stay as they were. |
| | A limit for the depth | It would repeat the element until the limit, or cut a deep tree. |
| Compare the objects | Compare the ids of the elements | A read has one object for each id ([021](../021-platform-element-store/000-investigation.md)). |
| Patch idb | Protect the walk in sim-use | The walk is in idb. A later idb has the same protection (`AXRawTranslationReader`), so an update can drop the patch. |

## Verification

- The E2E test in `DescribeUITests` opens Control Center and reads the screen.
  It fails with the build of `main` and passes with this change.
- On iOS 26.5 and iOS 27.2 the read gives 8 elements: the Dynamic Island one
  time, the two buttons at the top and the status bar. Control Center of these
  simulators shows no other controls.
- In Settings, Calendar and Reminders, two reads of each build in turn on the
  same screen gave the same raw tree. The comparison leaves out the process id
  and the order of the traits, which is different in each read.
- `AccessibilityTreeCycleTests` checks an element that is its own child, a
  longer cycle, and an element with two parents.
