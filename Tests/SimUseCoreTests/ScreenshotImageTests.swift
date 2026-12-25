// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore
import Testing

@Suite("Screenshot image size")
struct ScreenshotImageTests {
    @Test("the size comes from the PNG header")
    func header() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13] + Array("IHDR".utf8) + [0, 0, 4, 56, 0, 0, 9, 96])
        let image = try #require(ScreenshotImage(png: png, matchesUI: true))
        #expect(image == ScreenshotImage(width: 1080, height: 2400, matchesUI: true))
        #expect(image.summary == "1080x2400, same coordinates as `ui`")
    }

    @Test("other data has no size", arguments: [Data(), Data([0x89, 0x50, 0x4E, 0x47]), Data(repeating: 0, count: 64)])
    func notPNG(data: Data) {
        #expect(ScreenshotImage(png: data, matchesUI: true) == nil)
    }
}
