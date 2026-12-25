// SPDX-License-Identifier: Apache-2.0
import Foundation

/// What a caller must know about a screenshot to use its coordinates.
public struct ScreenshotImage: Codable, Equatable, Sendable {
    /// Pixels of the written file.
    public let width: Int
    public let height: Int
    /// True when a point in the image is the same point in `ui` and
    /// `tap --point`.
    public let matchesUI: Bool

    public init(width: Int, height: Int, matchesUI: Bool) {
        self.width = width
        self.height = height
        self.matchesUI = matchesUI
    }

    /// Reads the size from the header, so it also works on Linux. `nil` when
    /// the data is not a PNG.
    public init?(png: Data, matchesUI: Bool) {
        let header = [UInt8](png.prefix(24))
        guard header.count == 24, Array(header[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] else { return nil }
        func number(at offset: Int) -> Int {
            header[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
        }
        self.init(width: number(at: 16), height: number(at: 20), matchesUI: matchesUI)
    }

    /// For the line that says where the file is.
    public var summary: String {
        "\(width)x\(height), " + (matchesUI ? "same coordinates as `ui`" : "not the coordinates of `ui`")
    }
}
