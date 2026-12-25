# 026 — Screenshots in the size of the `ui` coordinates: Plan

| | |
| --- | --- |
| **Status** | Implemented, in review |
| **Anchor date** | 2026-12-25 |
| **Primary PRs** | (fill in on merge) |
| **Related** | [002 orientation](../002-ios-orientation-self-calibration/000-design.md) (open item "Screenshot rotation"), [010 display routing](../010-display-routing/000-plan.md) |

## Background

An agent reads a screenshot when the outline does not have what it needs, and
then taps a point that it saw in the image. On an iOS Simulator this has two
problems:

- **Size.** The image has every pixel of the panel: 1206x2622 for an iPhone 17,
  where `ui` and `tap --point` use 402x874 points. The agent must divide by the
  screen scale. The image also has nine times the pixels (four times on an
  iPad), and a model pays for them.
- **Orientation.** The main display is captured as the raw framebuffer, which
  is always the portrait panel. In landscape the image lies on its side, while
  the `ui` coordinates follow the interface.

## Goals

- By default, a point in the image is the same point in `ui` and `tap --point`,
  in each orientation and on each display.
- `--full-resolution` gives exactly the image of before, not turned.
- The output says when the image and `ui` do not share their coordinates.

**Non-goals:** Android (its `ui` uses pixels, so the two already agree),
physical devices (no tap by coordinates), `record-video`, `stream-video`.

## Design

`IOSSimScreenshotCommand` captures as before, then `ScreenshotLayout` decides
the size and the turn, and `ScreenshotRenderer` draws the image.

| Capture | Turn | Size in points |
| --- | --- | --- |
| Main display, idb framebuffer | CoreDevice `currentOrientation` | the panel, see below |
| iPhone Duo panels, `Resizable` scene (`simctl io`) | none, already upright | pixels / `pointScale` |

- **Orientation** comes from the display list that `screenshot` already reads
  to select the display, so it costs no extra call. `rot270`
  (`landscape-right`) needs three quarter turns clockwise, `rot90`
  (`landscape-left`) one.
- **The panel of an iPhone 12 or 13 mini** has 1080x2340 pixels at scale 3, but
  its interface has 375x812 points, not 360x780. The device type says so in
  `capabilities` (`canvasWidth` 1125, `canvasHeight` 2436). Only these two
  models have the entry. This needs no accessibility read, so `screenshot`
  still works when `ui` does not.
- **An app that does not fill the display** has `ui` coordinates that start at
  its own corner. An iPhone app on an iPad mini reads as 372x1133 and starts
  186 points to the right. The image shows the whole display.
- **`matchesUI` is true only when it is confirmed:** CoreDevice gave the
  rotation, and the frontmost app has the size of the image. In all other cases
  an advisory gives the reason: the rotation is unknown, the app is smaller, the
  interface turned during the capture, or the app could not be read. The
  screenshot itself never fails for these reasons. A Resize Mode capture is cut
  to the app and needs no check.
- **The inner display of an iPhone Duo** gives the app the size of the unrotated
  panel (669x951, also in landscape), so a turn during the capture cannot be
  seen there. Its home screen gives the size of the cover (466x678), which looks
  like a small app: `matchesUI` is false there, although the points agree.
- `--json` gets `width`, `height` and `matchesUI`.

## Alternatives & decisions

| Decision | Options considered | Chosen because |
| --- | --- | --- |
| Turn the image | Only make it smaller | In landscape a smaller image that lies on its side still gives wrong points |
| Size from the device type | Size of the accessibility root | A screenshot must also work when the accessibility tree cannot be read |
| Advisory for an app that does not fill the display | Cut the image to the app; find the offset with hit-tests | The user asked for the screen; the probes need a tree fetch |
| `--full-resolution` | `--native` | `--coordinate-space native` already names other coordinates |
| Android and physical devices accept the flag and ignore it | Reject it | A script for each platform can use one command line |

## Verification plan

Unit tests for the layout, for the pixels of each turn, for the mini and for
the forwarder. Live: `ScreenshotTests`, `FoldTests` and `ResizeModeTests` (the
screenshot cases), and a tap at a point that was found in a landscape image.

## Amendments

### 2026-12-25 — Results

- **Frames of `ui` drawn on the image** are at the correct elements on an
  iPhone 17 and a 13 mini (portrait, both landscapes), an iPad mini
  (upside-down, `landscape-left`) and the iPhone Duo (cover, inner panel in both
  orientations). In the Duo inner landscape image only the toolbar was checked,
  because the page was not loaded yet.
- **`tapPointFromImage`** finds a control in the image and taps that point. It
  passes in portrait and both landscapes; the version before fails in all three.
- **`--full-resolution`** gives the same bytes as the version before on the 13
  mini (portrait, `landscape-left`), the iPad mini and the Duo.
- **Time**, median of 12 runs, release build: iPhone 17 in landscape 435 ms
  before, 459 ms now; iPad mini 420 ms before, 478 ms now. `--full-resolution`
  takes the same time as before.
- **Small text**: at 402x874, Chinese text of 6 to 8 pt is blurred, text of 10
  pt and more is clear. The help text names `--full-resolution` for this.
- **The Resize Mode advisory** names the pixel size only with
  `--full-resolution`, because the default image has the size in points.
- `e2e/baseline/capture.py` reads its grid from the raw panel, so it passes
  `--full-resolution` when the option exists.
