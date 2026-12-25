// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import ImageIO
import SimUseCore
import Testing

@Suite("Screenshot Command Tests", .serialized, .enabled(if: isE2EEnabled))
struct ScreenshotTests {
    private static let pngMagic = Data([0x89, 0x50, 0x4E, 0x47])

    @Test("Top-level screenshot writes a real PNG to the given path")
    func screenshotToFile() async throws {
        let udid = try TestHelpers.requireSimulatorUDID()
        let simUsePath = try TestHelpers.getSimUsePath()
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("sim-use-screenshot-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: output) }

        let (_, _) = try await CommandRunner.run("\(simUsePath) screenshot --udid \(udid) --output \(output.path)")

        let data = try Data(contentsOf: output)
        #expect(data.prefix(4) == Self.pngMagic)
        #expect(data.count > 10_000, "screenshot should be a real image, got \(data.count) bytes")
    }

    @Test("screenshot --json returns an envelope whose path exists")
    func screenshotJSONEnvelope() async throws {
        let udid = try TestHelpers.requireSimulatorUDID()
        let simUsePath = try TestHelpers.getSimUsePath()
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("sim-use-screenshot-json-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: output) }

        // CommandRunner combines both streams; only stdout is the JSON envelope.
        let (stdout, _) = try await CommandRunner.run("\(simUsePath) screenshot --udid \(udid) --output \(output.path) --json 2>/dev/null")

        let json = try #require(
            try JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any],
            "expected a JSON envelope, got: \(stdout.prefix(200))"
        )
        #expect(json["ok"] as? Bool == true)
        let dataField = try #require(json["data"] as? [String: Any])
        let path = try #require(dataField["path"] as? String)
        #expect(FileManager.default.fileExists(atPath: path))
        let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
        #expect(bytes.prefix(4) == Self.pngMagic)
    }

    @Test("screenshot into an existing directory stamps a filename inside it")
    func screenshotToDirectory() async throws {
        let udid = try TestHelpers.requireSimulatorUDID()
        let simUsePath = try TestHelpers.getSimUsePath()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sim-use-screenshot-dir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        _ = try await CommandRunner.run("\(simUsePath) screenshot --udid \(udid) --output '\(dir.path)'")

        let entries = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let pngs = entries.filter { $0.pathExtension == "png" }
        #expect(pngs.count == 1, "expected exactly one stamped PNG, found \(entries.map(\.lastPathComponent))")
        if let png = pngs.first {
            let data = try Data(contentsOf: png)
            #expect(data.prefix(4) == Self.pngMagic)
        }
    }

    /// The point comes from the pixels alone, and the app says which button it
    /// got. A wrong size or a wrong turn hits another corner or none.
    @Test("a point that is found in the image can be tapped", arguments: ["portrait", "landscape-left", "landscape-right"])
    func tapPointFromImage(orientation: String) async throws {
        let udid = try TestHelpers.requireSimulatorUDID()
        try await TestHelpers.launchPlaygroundApp(to: "orientation-test")
        let result: Result<Void, Error>
        do {
            try await Self.checkPointFromImage(orientation: orientation, udid: udid)
            result = .success(())
        } catch {
            result = .failure(error)
        }
        // The portrait button of the app turns only the interface. The device
        // would stay in landscape for the next app.
        _ = try? await TestHelpers.runSimUseCommandAllowFailure("ios rotate portrait", simulatorUDID: udid)
        try result.get()
    }

    private static func checkPointFromImage(orientation: String, udid: String) async throws {
        try await TestHelpers.runSimUseCommand("ios rotate \(orientation)", simulatorUDID: udid)
        let shot = try await capture(udid: udid)
        let screen = try #require(try await screenSize(udid: udid))
        #expect(shot.image == ScreenshotImage(width: screen.width, height: screen.height, matchesUI: true))

        let corner = try topTrailingButton(shot.data)
        try await TestHelpers.runSimUseCommand("tap --point \(Int(corner.x)),\(Int(corner.y))", simulatorUDID: udid)
        #expect(try await OrientationTests.lastTappedCorner(udid: udid) == "corner-top-trailing", "tapped \(corner)")

        // The full image stays the raw panel: portrait, with each pixel.
        let full = try await capture(udid: udid, options: "--full-resolution")
        #expect(!full.image.matchesUI)
        #expect(full.image.height > full.image.width)
        #expect(full.image.height > max(screen.width, screen.height))
    }

    /// The file, and the fields that the command prints for it.
    private static func capture(udid: String, options: String = "") async throws -> (data: Data, image: ScreenshotImage) {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("sim-use-screenshot-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: output) }
        struct Envelope: Decodable { let data: ScreenshotImage }
        let (stdout, _) = try await CommandRunner.run(
            "\(try TestHelpers.getSimUsePath()) screenshot --json --output \(output.path) \(options) --udid \(udid) 2>/dev/null"
        )
        let image = try JSONDecoder().decode(Envelope.self, from: Data(stdout.utf8)).data
        let data = try Data(contentsOf: output)
        let file = try #require(ScreenshotImage(png: data, matchesUI: image.matchesUI))
        #expect(image == file, "the printed size is the size of the file")
        return (data, image)
    }

    private static func screenSize(udid: String) async throws -> (width: Int, height: Int)? {
        let root = try await TestHelpers.getUIState(simulatorUDID: udid)
        return root.frame.map { (Int($0.width.rounded()), Int($0.height.rounded())) }
    }

    /// The center of the light orange button in the top right quarter.
    private static func topTrailingButton(_ png: Data) throws -> CGPoint {
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var box = CGRect.null
        for y in 0..<image.height / 2 {
            for x in image.width / 2..<image.width {
                let pixel = pixels + y * context.bytesPerRow + x * 4
                guard pixel[0] > 240, (200...235).contains(pixel[1]), (150...205).contains(pixel[2]) else { continue }
                box = box.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        try #require(!box.isNull, "no orange button in the image")
        return CGPoint(x: box.midX, y: box.midY)
    }
}
