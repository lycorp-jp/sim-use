// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import CoreGraphics
import Foundation
import ImageIO
import SimUseCore
import Testing
import UniformTypeIdentifiers

@Suite("Screenshot in the ui coordinates")
struct ScreenshotRendererTests {
    private static let iPhone = NativePortraitSize(width: 402, height: 874)

    @Test("the layout has the size of the interface", arguments: [
        (DisplayOrientation.portrait, 402, 874, 0),
        (.landscapeLeft, 874, 402, 1),
        (.portraitUpsideDown, 402, 874, 2),
        (.landscapeRight, 874, 402, 3),
    ])
    func layout(orientation: DisplayOrientation, width: Int, height: Int, turns: Int) {
        let layout = ScreenshotLayout(panel: Self.iPhone, orientation: orientation)
        #expect(layout.width == width)
        #expect(layout.height == height)
        #expect(layout.quarterTurns == turns)
    }

    @Test("an upright capture is only made smaller")
    func uprightCapture() throws {
        let layout = try #require(ScreenshotLayout(uprightPixels: (width: 2853, height: 2007), pointScale: 3))
        #expect(layout.width == 951)
        #expect(layout.height == 669)
        #expect(layout.quarterTurns == 0)
        #expect(ScreenshotLayout(uprightPixels: (width: 2853, height: 2007), pointScale: 0) == nil)
    }

    /// A mark at a panel point must appear at the point that `ui` gives for
    /// it. The expected place comes from the mapping that taps use, so a
    /// wrong turn cannot agree with itself.
    @Test("a point in the image is the point that ui prints", arguments: DisplayOrientation.allCases)
    func pointsMatch(orientation: DisplayOrientation) throws {
        let mark = CGPoint(x: 60, y: 200)
        let png = try Self.panelImage(markAt: mark, scale: 3)
        let output = try ScreenshotRenderer.render(png, layout: ScreenshotLayout(panel: Self.iPhone, orientation: orientation))

        let expected = orientation.framebufferToUI(mark, native: Self.iPhone)
        let found = try Self.redCenter(output)
        #expect(abs(found.x - expected.x) <= 1 && abs(found.y - expected.y) <= 1, "found \(found), ui says \(expected)")
    }

    @Test("the iPhone mini uses its canvas, every other model its panel")
    func canvas() {
        let panel = NativePortraitSize(width: 360, height: 780)
        let mini: [AnyHashable: Any] = ["capabilities": ["displays": [
            ["displayType": "tvOut", "scale": 1, "width": 720, "height": 480],
            ["displayType": "integrated", "scale": 3, "width": 1080, "height": 2340, "canvasWidth": 1125, "canvasHeight": 2436],
        ]]]
        let other: [AnyHashable: Any] = ["displays": [["displayType": "integrated", "scale": 3, "width": 1080, "height": 2340]]]
        #expect(panel.canvas(deviceCapabilities: mini) == NativePortraitSize(width: 375, height: 812))
        #expect(panel.canvas(deviceCapabilities: other) == panel)
        #expect(panel.canvas(deviceCapabilities: nil) == panel)
    }

    @Test("only an app with the size of the image confirms the coordinates")
    func mismatch() {
        let iPad = NativePortraitSize(width: 744, height: 1133)
        let portrait = ScreenshotLayout(panel: iPad, orientation: .portrait)
        let landscape = ScreenshotLayout(panel: iPad, orientation: .landscapeRight)
        func kind(_ width: CGFloat, _ height: CGFloat, _ layout: ScreenshotLayout) -> CommandAdvisory.Kind? {
            ScreenshotAdvisory.mismatch(app: CGSize(width: width, height: height), layout: layout)?.kind
        }
        #expect(kind(744, 1133, portrait) == nil)
        #expect(kind(1133, 744, landscape) == nil)
        #expect(kind(372, 1133, portrait) == .screenshotAppInset)
        #expect(kind(372, 744, landscape) == .screenshotAppInset)
        #expect(kind(1133, 744, portrait) == .screenshotTurned)
        #expect(kind(744, 1133, landscape) == .screenshotTurned)
        #expect(kind(0, 0, portrait) == .screenshotAppUnknown)
    }

    /// The app has the size of the unrotated panel in each orientation.
    @Test("on the inner display of an iPhone Duo the rotation must be known")
    func innerDisplayMismatch() {
        func inner(isRotationReported: Bool) -> SimulatorDisplay {
            SimulatorDisplay(
                displayID: 3, uniqueID: "inner", name: "LCD-1", kind: .integrated, isPrimary: false, isActive: true, backlightState: nil,
                rotation: isRotationReported ? .rot90 : .rot0, isRotationReported: isRotationReported,
                pixelWidth: 2007, pixelHeight: 2853, pointScale: 3
            )
        }
        let landscape = ScreenshotLayout(panel: NativePortraitSize(width: 669, height: 951), orientation: .landscapeLeft)
        func kind(_ width: CGFloat, _ height: CGFloat, isRotationReported: Bool) -> CommandAdvisory.Kind? {
            ScreenshotAdvisory.mismatch(
                app: CGSize(width: width, height: height), layout: landscape, secondary: inner(isRotationReported: isRotationReported)
            )?.kind
        }
        #expect(kind(669, 951, isRotationReported: true) == nil)
        #expect(kind(669, 871, isRotationReported: true) == .screenshotAppInset)
        #expect(kind(669, 951, isRotationReported: false) == .screenshotOrientationUnknown)
    }

    @Test("data that is not an image is an error")
    func invalidData() {
        #expect(throws: CLIError.self) {
            try ScreenshotRenderer.render(Data("no".utf8), layout: ScreenshotLayout(panel: Self.iPhone, orientation: .portrait))
        }
    }

    // MARK: - Images

    /// A white panel with a red 8x8 pt square around `mark`.
    private static func panelImage(markAt mark: CGPoint, scale: CGFloat) throws -> Data {
        let width = Int(iPhone.width * scale), height = Int(iPhone.height * scale)
        let context = try #require(bitmap(width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: (mark.x - 4) * scale, y: CGFloat(height) - (mark.y + 4) * scale, width: 8 * scale, height: 8 * scale))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// The center of the red pixels, from the top left corner.
    private static func redCenter(_ png: Data) throws -> CGPoint {
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let context = try #require(bitmap(width: image.width, height: image.height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var x = 0.0, y = 0.0, count = 0.0
        for row in 0..<image.height {
            for column in 0..<image.width {
                let pixel = pixels + row * context.bytesPerRow + column * 4
                guard pixel[0] > 200, pixel[1] < 60, pixel[2] < 60 else { continue }
                x += Double(column) + 0.5; y += Double(row) + 0.5; count += 1
            }
        }
        try #require(count > 0)
        return CGPoint(x: x / count, y: y / count)
    }

    private static func bitmap(width: Int, height: Int) -> CGContext? {
        CGColorSpace(name: CGColorSpace.sRGB).flatMap {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: $0,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        }
    }
}
