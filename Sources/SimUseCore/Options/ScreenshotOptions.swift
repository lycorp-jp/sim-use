// SPDX-License-Identifier: Apache-2.0
import ArgumentParser

/// Options that each `screenshot` verb shares.
public struct ScreenshotOptions: ParsableArguments {
    @Flag(
        name: .customLong("full-resolution"),
        help: "Keep every pixel of the screen, for example to read small text. By default an iOS Simulator image has the size and orientation of the `ui` coordinates, so that a point in the image is a point for `tap --point`; the full image is always the panel's own orientation on the main display. Android and physical iOS devices always give the full image."
    )
    public var fullResolution: Bool = false

    public init() {}
}
