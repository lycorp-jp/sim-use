// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import DeviceInputProtocol
import Foundation
import Testing

/// Needs a physical iPhone or iPad: `make e2e-device`.
@Suite("Physical device input", .serialized, .enabled(if: isDeviceE2EEnabled))
struct IOSDeviceInputE2ETests {
    typealias E2E = IOSDeviceE2E

    /// Points away from the edges, where the system has gestures of its own.
    private func points(in size: [Double]) -> [CGPoint] {
        [(0.2, 0.3), (0.8, 0.35), (0.25, 0.75), (0.7, 0.62)].map {
            CGPoint(x: (size[0] * $0.0).rounded() + 0.5, y: (size[1] * $0.1).rounded() + 0.25)
        }
    }

    @Test("a tap arrives at its point")
    func tap() async throws {
        try await E2E.launch()
        try await tapAndCheck()
    }

    // Each step in this order is a turn by 90 degrees.
    @Test("a tap arrives at its point after a turn", .needsTurnByCommand, arguments: IOSDeviceE2E.Orientation.turned)
    func tapAfterTurn(orientation: IOSDeviceE2E.Orientation) async throws {
        try await E2E.launch()
        try await E2E.turn(to: orientation)
        try await tapAndCheck()
        try await E2E.turn(to: .portrait)
    }

    private func tapAndCheck() async throws {
        let targets = points(in: try await E2E.interface().size)
        for target in targets { try await E2E.run("tap -x \(target.x) -y \(target.y)") }

        let touches = try await E2E.touches()
        for phase in ["down", "up"] {
            let arrived = touches.filter { $0.phase == phase }.map(\.point)
            try #require(arrived.count == targets.count, "\(phase): \(touches.map { "\($0.phase) \($0.x),\($0.y)" })")
            for (target, point) in zip(targets, arrived) {
                #expect(point.error(to: target) <= 1, "\(phase): sent \(target), arrived \(point)")
            }
        }
    }

    @Test("--point is the same as -x and -y")
    func tapPoint() async throws {
        try await E2E.launch()
        try await E2E.run("tap --point 200,400")
        let down = try #require(try await E2E.touches().first { $0.phase == "down" })
        #expect(down.point.error(to: CGPoint(x: 200, y: 400)) <= 1)
    }

    @Test("a press holds for its duration", arguments: [
        ("long-press -x 200 -y 400", 0.8), ("tap -x 200 -y 400 --duration 0.5", 0.5), ("tap -x 200 -y 400 --duration 4.9", 4.9),
    ])
    func hold(command: String, seconds: Double) async throws {
        try await E2E.launch()
        try await E2E.run(command)
        let touches = try await E2E.touches()
        let down = try #require(touches.first { $0.phase == "down" })
        let up = try #require(touches.first { $0.phase == "up" })
        #expect(abs(up.time - down.time - seconds) <= 0.1, "held for \(up.time - down.time) s")
        #expect(up.point.error(to: down.point) <= 1)
    }

    @Test("a swipe goes from its start to its end in its duration", arguments: [(0.3, 2), (0.6, 6)])
    func swipe(seconds: Double, moves: Int) async throws {
        try await E2E.launch()
        let (start, end) = (CGPoint(x: 100, y: 600), CGPoint(x: 260, y: 300))
        try await E2E.run("swipe --start-x \(start.x) --start-y \(start.y) --end-x \(end.x) --end-y \(end.y) --duration \(seconds)")
        let touches = try await E2E.touches()
        let down = try #require(touches.first { $0.phase == "down" })
        let up = try #require(touches.first { $0.phase == "up" })
        #expect(down.point.error(to: start) <= 1, "started at \(down.point)")
        #expect(up.point.error(to: end) <= 1, "ended at \(up.point)")
        #expect(touches.filter { $0.phase == "move" }.count >= moves)
        #expect(abs(up.time - down.time - seconds) <= 0.2, "took \(up.time - down.time) s")
    }

    @Test("Home leaves the app")
    func home() async throws {
        try await E2E.launch()
        try await E2E.run("button home")
        try await E2E.waitUntil("the Playground is in the background") {
            try await E2E.touches().contains { $0.phase == "background" }
        }
    }

    @Test("a point from a screenshot, divided by the scale, is the point to tap")
    func screenshotPoint() async throws {
        try await E2E.launch()
        try await tapMarkOfScreenshot()
    }

    @Test("a point from a screenshot in landscape is the point to tap", .needsTurnByCommand)
    func screenshotPointAfterTurn() async throws {
        try await E2E.launch()
        try await E2E.turn(to: .landscapeLeft)
        try await tapMarkOfScreenshot()
        try await E2E.turn(to: .portrait)
    }

    private func tapMarkOfScreenshot() async throws {
        let scene = try await E2E.scene()
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("device-\(UUID().uuidString).png").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await E2E.run("screenshot --output '\(path)'")

        let mark = try ScreenshotMark(magentaIn: path)
        let scale = mark.imageSize.width / scene.screen[0]
        #expect(scale == mark.imageSize.height / scene.screen[1])
        #expect([2, 3].contains(scale))
        try await E2E.run("tap -x \(mark.center.x / scale) -y \(mark.center.y / scale)")

        let shown = try #require(scene.elements.first { $0.id == "mark" }).center
        let down = try #require(try await E2E.touches().first { $0.phase == "down" })
        #expect(down.point.error(to: shown) <= 1, "the mark is at \(shown), the tap arrived at \(down.point)")
    }

    /// After a turn by 180 degrees an iPad often keeps the old orientation of
    /// its display. A tap must then be refused, and never go to the opposite point.
    @Test("after half a turn a tap is refused or arrives at its point", .needsTurnByCommand)
    func halfTurn() async throws {
        try await E2E.launch()
        var orientation = E2E.Orientation.portrait
        try await E2E.turn(to: orientation)
        var refused = 0
        for _ in 0..<6 {
            orientation = orientation.opposite
            try await E2E.turn(to: orientation, atOnce: true)
            let before = try await E2E.touches().count
            let target = CGPoint(x: 200, y: 400)
            let result = try await CommandRunner.run("""
            '\(try TestHelpers.getSimUsePath())' tap -x 200 -y 400 --json --device '\(try E2E.variable("DEVICE_UDID"))' 2>/dev/null
            """, allowFailure: true, timeout: 60)
            let arrived = try await E2E.touches().dropFirst(before)
            if result.exitCode == 0 {
                let down = try #require(arrived.first { $0.phase == "down" })
                #expect(down.point.error(to: target) <= 1, "arrived at \(down.point)")
            } else {
                refused += 1
                let failure = try JSONDecoder().decode(E2E.Failure.self, from: Data(result.output.utf8))
                #expect(failure.code == "stale_orientation")
                #expect(arrived.isEmpty)
                // A turn by 90 degrees repairs the report.
                try await E2E.turn(to: .landscapeLeft)
                try await E2E.turn(to: orientation)
            }
        }
        print("The iPad kept the old orientation after \(refused) of 6 half turns.")
        try await E2E.turn(to: .portrait)
    }

    @Test("a point outside the screen is refused")
    func offScreen() async throws {
        try await E2E.launch()
        #expect(try await E2E.refusal("tap -x 5000 -y 10").code == "point_off_screen")
        #expect(try await E2E.touches().isEmpty)
    }

    @Test("the commands that read the screen still work")
    func accessibilityCommands() async throws {
        try await E2E.launch()
        #expect(try await E2E.run("ui").contains("Record me"))
        try await E2E.run("tap --label 'Record me'")
        struct Event: Decodable { let id: String? }
        try await E2E.waitUntil("the button records its press") {
            try await E2E.lines(Event.self, "touch-record/events.jsonl").contains { $0.id == "record-me" }
        }
    }
}

/// Needs a person at the device: `make e2e-device ARGS=--manual`.
@Suite("Physical device input by hand", .serialized, .enabled(if: isManualDeviceE2EEnabled, "Needs a person at the device: --manual."))
struct IOSDeviceManualE2ETests {
    typealias E2E = IOSDeviceE2E

    private func ask(_ text: String) throws {
        let prompts = try FileHandle(forWritingTo: URL(fileURLWithPath: try E2E.variable("SIM_USE_E2E_DEVICE_PROMPTS")))
        defer { try? prompts.close() }
        try prompts.seekToEnd()
        try prompts.write(contentsOf: Data("\n>>> \(text)\n\n".utf8))
    }

    private func isLocked() async throws -> Bool {
        let output = try await E2E.devicectl("device info lockState --json-output -")
        struct Response: Decodable {
            struct Result: Decodable { let passcodeRequired: Bool }
            let result: Result
        }
        return try JSONDecoder().decode(Response.self, from: Data(output.utf8)).result.passcodeRequired
    }

    @Test("a locked device is refused")
    func locked() async throws {
        try await E2E.launch()
        try ask("Lock the device.")
        try await E2E.waitUntil("the device is locked", timeout: 60) { try await isLocked() }
        #expect(try await E2E.refusal("tap -x 200 -y 400").code == "device_locked")
        #expect(try await E2E.refusal("tap '#record-me'").code == "device_locked")
        #expect(try await E2E.refusal("button home").code == "device_locked")
        try ask("Unlock the device.")
        try await E2E.waitUntil("the device is unlocked", timeout: 60) { try await !isLocked() }
    }

    @Test("a device that is turned by hand gets the tap at its point", arguments: ["landscape-left", "landscape-right"])
    func turned(orientation: String) async throws {
        try await E2E.launch()
        try ask("Turn the device by hand until the Playground is in \(orientation).")
        try await E2E.waitUntil("the Playground is in \(orientation)", timeout: 60) {
            try await E2E.interface().orientation == orientation
        }
        try await Task.sleep(for: .seconds(1))
        try await E2E.run("tap -x 300 -y 200")
        let down = try #require(try await E2E.touches().first { $0.phase == "down" })
        #expect(down.point.error(to: CGPoint(x: 300, y: 200)) <= 1, "arrived at \(down.point)")
        try await E2E.expectTapOnButton()
    }

    /// Reads the connection and sends nothing. Fails when the device cannot be reached.
    private func transport() async throws -> String {
        let output = try await E2E.devicectl("device info details --json-output -")
        return try DeviceState.connection(details: Data(output.utf8)).transport
    }

    @Test("a device without a cable is refused")
    func unplugged() async throws {
        try await E2E.launch()
        try ask("Unplug the cable, and do not lock the device. It must be on the same Wi-Fi network as this Mac.")
        try await E2E.waitUntil("the device is connected by Wi-Fi", timeout: 60) { try await transport() == "localNetwork" }
        #expect(try await E2E.refusal("tap -x 200 -y 400").code == "device_not_wired")
        #expect(try await E2E.refusal("tap '#record-me'").code == "device_not_wired")
        try ask("Connect the cable again.")
        try await E2E.waitUntil("the device is connected by cable", timeout: 60) { try await transport() == "wired" }
        #expect(try await E2E.touches().isEmpty)
        try await E2E.run("tap -x 200 -y 400")
        let down = try #require(try await E2E.touches().first { $0.phase == "down" })
        #expect(down.point.error(to: CGPoint(x: 200, y: 400)) <= 1, "arrived at \(down.point)")
    }
}
