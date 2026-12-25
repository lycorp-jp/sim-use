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

    @Test("an app that does not fill the display gets an advisory")
    func appInset() {
        let iPad = NativePortraitSize(width: 744, height: 1133)
        let portrait = ScreenshotLayout(panel: iPad, orientation: .portrait)
        let landscape = ScreenshotLayout(panel: iPad, orientation: .landscapeRight)
        #expect(ScreenshotAdvisory.appInset(app: CGSize(width: 372, height: 1133), layout: portrait)?.kind == .screenshotAppInset)
        #expect(ScreenshotAdvisory.appInset(app: CGSize(width: 372, height: 744), layout: landscape)?.kind == .screenshotAppInset)
        #expect(ScreenshotAdvisory.appInset(app: CGSize(width: 744, height: 1133), layout: portrait) == nil)
        #expect(ScreenshotAdvisory.appInset(app: CGSize(width: 1133, height: 744), layout: landscape) == nil)
        #expect(ScreenshotAdvisory.appInset(app: .zero, layout: portrait) == nil)
        // The device turned between the capture and the read of the app.
        #expect(ScreenshotAdvisory.appInset(app: CGSize(width: 1133, height: 744), layout: portrait) == nil)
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
