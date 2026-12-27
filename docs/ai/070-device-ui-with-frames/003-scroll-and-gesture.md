# 003 — Scroll and gesture presets on a physical device

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-28 |
| **Related** | [000](000-plan.md), [002](002-actions.md), [054](../054-scroll-until.md) |

## Scroll

`scroll` uses `ScrollEngine` as on the other platforms. `PhysicalScroll` gives it a
read and a swipe:

- **Read**: a complete read of `DeviceScreenReader`, one session for each. The app
  has no name here, so the process tells that a different app came to the front.
- **Swipe**: one input of 0.5 s through the input helper, which checks the state of
  the device again before each one.

The engine needs the elements and not only a digest, so the fast read of
[002](002-actions.md#the-watch-after-an-action) is of no use. A step is one swipe and
two or three complete reads.

The time limit is also that of a read that has started. When nothing was sent, the
error says so.

## Gesture presets

The presets use the size and the orientation of the screen, as `ui` does.

- `scroll-*` and the edge presets are one swipe.
- `pinch-in` and `pinch-out` use the pinch of idb: two fingers on a horizontal line
  through the centre. sim-use checks that the four ends are on the screen.
- `rotate-*` is refused. idb has no such input, and a different input from many small
  steps would need a change of the helper.
- An input can take less than 5 s, the same as for the others.

After a preset, the watch of [002](002-actions.md) gives the result.

## Measurements

MEASURE

## Limits

- `ui` does not print the line `More below`: the device does not tell which view can
  scroll.
- A swipe from the top or bottom edge can open a part of the system. It is sent, and
  the watch tells what is on the screen then.
