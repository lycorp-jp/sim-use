// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import ImageIO
import SimUseCore
import UniformTypeIdentifiers

/// How a captured image becomes one in the `ui` coordinates.
/// Work record: docs/ai/026-screenshot-points/000-plan.md.
struct ScreenshotLayout: Equatable {
    let width: Int
    let height: Int
    /// Clockwise.
    let quarterTurns: Int

    /// The main display of a single-display device: idb gives the raw
    /// framebuffer, which is always the portrait panel.
    init(panel: NativePortraitSize, orientation: DisplayOrientation) {
        let size = orientation.uiSize(native: panel)
        width = Int(size.width.rounded())
        height = Int(size.height.rounded())
        switch orientation {
        case .portrait: quarterTurns = 0
        case .landscapeLeft: quarterTurns = 1
        case .portraitUpsideDown: quarterTurns = 2
        case .landscapeRight: quarterTurns = 3
        }
    }

    /// `simctl io screenshot --display`: the image is already upright.
    init?(uprightPixels pixels: (width: Int, height: Int), pointScale: Double) {
        guard pointScale > 0 else { return nil }
        width = Int((Double(pixels.width) / pointScale).rounded())
        height = Int((Double(pixels.height) / pointScale).rounded())
        quarterTurns = 0
    }
}

extension NativePortraitSize {
    /// The interface size of a panel. The iPhone 12 and 13 mini draw a canvas
    /// of 1125x2436 and shrink it to a panel of 1080x2340, so pixels / scale
    /// is 4% too small there. Their device type has the canvas; no other
    /// model has the entry.
    func canvas(deviceCapabilities: [AnyHashable: Any]?) -> NativePortraitSize {
        let capabilities = deviceCapabilities?["capabilities"] as? [AnyHashable: Any] ?? deviceCapabilities
        let displays = capabilities?["displays"] as? [[AnyHashable: Any]]
        guard let display = displays?.first(where: { $0["displayType"] as? String == "integrated" }),
              let scale = (display["scale"] as? NSNumber)?.doubleValue, scale > 0,
              let width = (display["canvasWidth"] as? NSNumber)?.doubleValue, width > 0,
              let height = (display["canvasHeight"] as? NSNumber)?.doubleValue, height > 0
        else { return self }
        return NativePortraitSize(width: width / scale, height: height / scale)
    }
}

enum ScreenshotRenderer {
    static func render(_ png: Data, layout: ScreenshotLayout) throws -> Data {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw CLIError(errorDescription: "The captured screenshot could not be read.") }

        // The color space of the capture keeps its colors; one that a bitmap
        // cannot use falls back to sRGB.
        let spaces = [image.colorSpace, CGColorSpace(name: CGColorSpace.sRGB)].compactMap { $0 }
        guard let context = spaces.lazy.compactMap({ space in
            CGContext(
                data: nil, width: layout.width, height: layout.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        }).first else {
            throw CLIError(errorDescription: "Could not create a \(layout.width)x\(layout.height) image for the screenshot.")
        }
        context.interpolationQuality = .high
        context.translateBy(x: CGFloat(layout.width) / 2, y: CGFloat(layout.height) / 2)
        context.rotate(by: -CGFloat(layout.quarterTurns) * .pi / 2)
        let sideways = layout.quarterTurns % 2 != 0
        let width = CGFloat(sideways ? layout.height : layout.width)
        let height = CGFloat(sideways ? layout.width : layout.height)
        context.draw(image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))

        let output = NSMutableData()
        guard let result = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { throw CLIError(errorDescription: "Could not write the screenshot as PNG.") }
        CGImageDestinationAddImage(destination, result, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CLIError(errorDescription: "Could not write the screenshot as PNG.")
        }
        return output as Data
    }
}

/// Why a point in the image may not be a point in `ui`.
enum ScreenshotAdvisory {
    static let orientationUnknown = CommandAdvisory(
        kind: .screenshotOrientationUnknown,
        message: "The orientation of the simulator could not be read, so the screenshot shows it in portrait. If the device is rotated, do not tap at points from this image."
    )

    /// `nil` only when the app has the size of the image, so that both count
    /// from the same corner. `app` is `nil` when it could not be read.
    ///
    /// `secondary` is the inner display of an iPhone Duo. The app always has
    /// the size of the unrotated panel there, so it does not show a turn. Taps
    /// use the reported rotation without a check, so it must be known.
    static func mismatch(app: CGSize?, layout: ScreenshotLayout, secondary: SimulatorDisplay? = nil) -> CommandAdvisory? {
        if let secondary, !secondary.isRotationReported {
            return CommandAdvisory(
                kind: .screenshotOrientationUnknown,
                message: "The orientation of the display could not be read, so a tap at a point from this image can hit another place. Take the screenshot again before you tap."
            )
        }
        guard let app, app.width > 0, app.height > 0 else {
            return CommandAdvisory(
                kind: .screenshotAppUnknown,
                message: "The app could not be read, so it is not known if it fills the display. If it does, points of this image are correct for a tap."
            )
        }
        func matches(_ width: Int, _ height: Int) -> Bool {
            abs(app.width - CGFloat(width)) <= 1 && abs(app.height - CGFloat(height)) <= 1
        }
        if matches(layout.width, layout.height) { return nil }
        if matches(layout.height, layout.width) {
            return secondary != nil ? nil : CommandAdvisory(
                kind: .screenshotTurned,
                message: "The interface turned while the screenshot was taken. Do not tap at points from this image; take it again."
            )
        }
        return CommandAdvisory(
            kind: .screenshotAppInset,
            message: "The app reports \(Int(app.width.rounded()))x\(Int(app.height.rounded())) on the \(layout.width)x\(layout.height) display, so this image and `ui` can count from different corners. Take points for a tap from `ui`."
        )
    }
}
