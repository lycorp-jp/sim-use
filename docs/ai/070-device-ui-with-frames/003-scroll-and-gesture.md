# 003 — Scroll and gesture presets on a physical device

| | |
| --- | --- |
| **Status** | Implemented |
| **Anchor date** | 2026-12-28 |
| **Related** | [000](000-plan.md), [002](002-actions.md), [034](../034-scroll-until/) |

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

The time limit starts with the command. It is also that of the state of the device and of
a read that has started. When nothing was sent, the error says so.

The input helper can refuse a swipe, for example when the device was locked. That is not
a swipe with an unknown result: the first one gives the error of the helper, and a later
one says how many scrolls were sent (`scroll_refused`). Both keep the `code` of the
helper. The advisories of the helper appear one time for the command.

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

Release build, iPad Pro 11 (iPadOS 26.7.4, cable), complete time of the command:

| Command | Native screen | Web page, 120 buttons |
| --- | --- | --- |
| `scroll down` | 4.4 to 6.1 s | not measured |
| `scroll --until`, target after 1 scroll | 6.0 to 7.1 s | 8.1 s |
| `scroll --until`, target after 2 scrolls | not measured | 13.0 s |
| `scroll --until`, no such target, end after 2 scrolls | 9.2 and 12.7 s | not measured |
| `gesture scroll-up`, with the watch | 3.7 s | not measured |
| `gesture scroll-up --no-wait` | 2.6 s | not measured |
| `gesture pinch-in`, `pinch-out` | 3.7 and 4.3 s | not measured |
| `gesture` from an edge | 3.4 to 3.6 s | not measured |

So one more scroll costs 3 to 5 s. In 15 s, the default of the other platforms, a search
can do two or three: on the web page it ended after two, before a target that was
farther away. The default on a device is thus 45 s, which is sufficient for 8 to 12
scrolls, more than the default `--max-scrolls` of 6. At the limit the error says how many
scrolls were sent.

All four edge presets were sent and changed the screen.

## Limits

- `ui` does not print the line `More below`: the device does not tell which view can
  scroll.
- A swipe from the top or bottom edge can open a part of the system. It is sent, and
  the watch tells what is on the screen then.
