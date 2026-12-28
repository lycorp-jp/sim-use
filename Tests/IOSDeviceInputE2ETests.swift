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
        try await E2E.openAgainWithoutTouches()
        let targets = points(in: try await E2E.interface().size)
        var outputs: [String] = []
        for target in targets { outputs.append(try await E2E.run("tap -x \(target.x) -y \(target.y)")) }

        let touches = try await E2E.touches()
        // A touch that another app got, such as an alert of iOS, is not in the record.
        let screen = touches.count < 2 * targets.count ? try await E2E.run("ui") : ""
        for phase in ["down", "up"] {
            let arrived = touches.filter { $0.phase == phase }.map(\.point)
            try #require(
                arrived.count == targets.count,
                "\(phase): \(touches.map { "\($0.phase) \($0.x),\($0.y)" }), the taps said: \(outputs), then on the screen: \(screen)")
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
        ("touch -x 200 -y 400 --down --up --delay 1.5", 1.5), ("touch -x 200 -y 400 --down --up", 0.1),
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

    @Test("a key is held for its duration", arguments: [("key 4", 4, 0.05), ("key 74", 74, 0.05), ("key 42 --duration 4.9", 42, 4.9)])
    func key(command: String, usage: Int, seconds: Double) async throws {
        try await E2E.launch()
        try await E2E.run(command)
        let keys = try await E2E.keys()
        try #require(keys.map(\.phase) == ["down", "up"] && keys.allSatisfy { $0.usage == usage }, "\(keys)")
        #expect(abs(keys[1].time - keys[0].time - seconds) <= 0.1, "held for \(keys[1].time - keys[0].time) s")
    }

    @Test("a combination holds its modifiers around the key")
    func keyCombination() async throws {
        try await E2E.launch()
        try await E2E.run("key-combo --modifiers 227,225 --key 4")
        let keys = try await E2E.keys()
        // The app gets the modifiers of one moment in any order.
        #expect(keys.map(\.phase) == ["down", "down", "down", "up", "up", "up"], "\(keys)")
        #expect(keys.filter { $0.usage == 4 }.count == 2 && keys.count == 6 && keys[2].usage == 4 && keys[3].usage == 4, "\(keys)")
        #expect(Set(keys.prefix(2).map(\.usage)) == [225, 227], "\(keys)")
    }

    @Test("a sequence that needs two parts arrives completely, in order and with its delay")
    func keySequence() async throws {
        try await E2E.launch()
        let usages = (0..<60).map { 4 + $0 % 26 }
        try await E2E.run("key-sequence --keycodes \(usages.map(String.init).joined(separator: ",")) --delay 0.1")
        let keys = try await E2E.keys()
        let (down, up) = (keys.filter { $0.phase == "down" }, keys.filter { $0.phase == "up" })
        #expect(down.map(\.usage) == usages)
        #expect(up.map(\.usage) == usages)
        let gaps = zip(down.dropFirst(), up).map { $0.time - $1.time }
        #expect(gaps.allSatisfy { $0 >= 0.08 }, "\(gaps)")
        print("the longest gap between two keys: \(gaps.max() ?? 0) s")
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

    /// The iPad can keep the old orientation of its display after a turn by 180
    /// degrees, and after a turn that starts before the end of another one. A
    /// tap must then be refused, and never go to another point.
    @Test("after fast turns a tap is refused or arrives at its point", .needsTurnByCommand, arguments: [[2], [1, 1]])
    func fastTurns(turns: [Int]) async throws {
        try await E2E.launch()
        var orientation = E2E.Orientation.portrait
        try await E2E.turn(to: orientation)
        var refused = 0
        for _ in 0..<6 {
            for quarters in turns.dropLast() {
                orientation = quarters == 1 ? orientation.next : orientation.opposite
                try await E2E.devicectl("device orientation set \(orientation.rawValue)")
            }
            orientation = turns.last == 1 ? orientation.next : orientation.opposite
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
                // What the hint tells to do.
                try await E2E.devicectl("device orientation set faceUp")
                try await Task.sleep(for: .seconds(2))
                try await E2E.run("tap -x 200 -y 400")
                let down = try #require(try await E2E.touches().dropFirst(before).first { $0.phase == "down" })
                #expect(down.point.error(to: target) <= 1, "after the repair, arrived at \(down.point)")
            }
        }
        print("The iPad kept the old orientation after \(refused) of 6 turns by \(turns) quarters.")
        try await E2E.turn(to: .portrait)
    }

    @Test("a point outside the screen is refused")
    func offScreen() async throws {
        try await E2E.launch()
        #expect(try await E2E.refusal("tap -x 5000 -y 10").code == "point_off_screen")
        #expect(try await E2E.touches().isEmpty)
    }

    /// `scripts/test-runner-device.sh --taps 500` is the long run: without a
    /// helper that stays, the device loses short taps from about 450.
    @Test("one helper sends many inputs, and the input service stays healthy")
    func manyInputs() async throws {
        try await E2E.launch()
        let count = Int(ProcessInfo.processInfo.environment["SIM_USE_E2E_DEVICE_TAPS"] ?? "") ?? 20
        func place(_ index: Int) -> CGPoint { CGPoint(x: 120 + index % 11 * 20, y: 250 + index % 17 * 20) }
        try await E2E.run("tap -x 120 -y 250")
        let (helper, service) = (try await E2E.helperPIDs(), try await E2E.inputServicePID())
        try #require(helper.count == 1 && service != nil)

        var times: [Double] = []
        for index in 1..<count {
            let start = Date()
            try await E2E.run("tap -x \(place(index).x) -y \(place(index).y)")
            times.append(Date().timeIntervalSince(start))
        }
        let touches = try await E2E.touches()
        for phase in ["down", "up"] {
            let arrived = touches.filter { $0.phase == phase }.map(\.point)
            try #require(arrived.count == count, "\(phase): \(arrived.count) of \(count)")
            #expect(arrived.enumerated().allSatisfy { $1.error(to: place($0)) <= 1 })
        }
        for _ in 0..<5 {
            let before = try await E2E.touches().count
            try await E2E.run("swipe --start-x 200 --start-y 260 --end-x 200 --end-y 600 --duration 1 --delta 10")
            let moves = try await E2E.touches().dropFirst(before).filter { $0.phase == "move" }.map(\.time)
            let gap = zip(moves.dropFirst(), moves).map(-).max() ?? 1
            #expect(moves.count >= 33 && gap <= 0.062, "\(moves.count) moves, largest gap \(gap) s")
        }
        #expect(try await E2E.helperPIDs() == helper)
        #expect(try await E2E.inputServicePID() == service)

        // The same build with a helper for each input, as a comparison.
        var alone: [Double] = []
        for _ in 0..<min(12, count) {
            let start = Date()
            try await E2E.run("tap -x 200 -y 400", environment: "SIM_USE_NO_DAEMON=1")
            alone.append(Date().timeIntervalSince(start))
        }
        func median(_ values: [Double]) -> String { String(format: "%.2f s", values.sorted()[values.count / 2]) }
        print("Median time of a tap: \(median(times)) with the helper that stays, \(median(alone)) with a helper for each input.")
    }

    @Test("after a restart of the input service the next tap arrives")
    func restartedService() async throws {
        try await E2E.launch()
        try await E2E.run("tap -x 200 -y 300")
        let helper = try await E2E.helperPIDs()
        let service = try #require(try await E2E.inputServicePID())
        try await E2E.devicectl("device process signal --signal SIGKILL --pid \(service)")
        try await E2E.waitUntil("the input service is gone") { try await E2E.inputServicePID() != service }
        try await E2E.run("tap -x 200 -y 500")
        // The first input of a new service: its release must arrive too.
        try await E2E.requireTaps(at: [CGPoint(x: 200, y: 300), CGPoint(x: 200, y: 500)])
        #expect(try await E2E.helperPIDs().count == 1)
        #expect(try await E2E.helperPIDs() != helper)
    }

    @Test("after a crash of the helper the next tap arrives, and one helper runs")
    func crashedHelper() async throws {
        try await E2E.launch()
        try await E2E.run("tap -x 200 -y 300")
        let helper = try #require(try await E2E.helperPIDs().first)
        #expect(kill(helper, SIGKILL) == 0)
        try await E2E.run("tap -x 200 -y 500")
        try await E2E.requireTaps(at: [CGPoint(x: 200, y: 300), CGPoint(x: 200, y: 500)])
        #expect(try await E2E.helperPIDs().count == 1)
        #expect(try await E2E.helperPIDs() != [helper])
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
        try await E2E.run("tap -x 200 -y 300")
        try ask("Lock the device.")
        try await E2E.waitUntil("the device is locked", timeout: 60) { try await isLocked() }
        #expect(try await E2E.refusal("tap -x 200 -y 400").code == "device_locked")
        #expect(try await E2E.refusal("tap '#record-me'").code == "device_locked")
        #expect(try await E2E.refusal("button home").code == "device_locked")
        #expect(try await E2E.refusal("type Hello123").code == "device_locked")
        // The top-level command refuses at the screen read. Check the
        // independent gate in idb, too, without going through that read.
        let helper = URL(fileURLWithPath: try TestHelpers.getSimUsePath())
            .deletingLastPathComponent().appendingPathComponent("sim-use-device-input")
        let request = DeviceInputRequest(udid: try E2E.variable("DEVICE_UDID"), input: .keyboard(.type([.init(usage: 27, shift: false)])))
        let payload = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        let result = try await CommandRunner.run(
            "printf '%s' '\(payload)' | '\(helper.path)' '\(DeviceInputProtocol.version)' send - 2>/dev/null", allowFailure: true)
        #expect(result.exitCode != 0)
        #expect(try JSONDecoder().decode(DeviceInputReply.self, from: Data(result.output.utf8)).failure?.code == .deviceLocked)
        try ask("Unlock the device, and leave the Playground in front.")
        try await E2E.waitUntil("the device is unlocked", timeout: 60) { try await !isLocked() }
        try await Task.sleep(for: .seconds(3))
        // The helper from before the lock must still reach the device.
        try await E2E.run("tap -x 200 -y 500")
        try await E2E.requireTaps(at: [CGPoint(x: 200, y: 300), CGPoint(x: 200, y: 500)])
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
        try await E2E.run("tap -x 200 -y 300")
        try ask("Unplug the cable, and do not lock the device. It must be on the same Wi-Fi network as this Mac.")
        try await E2E.waitUntil("the device is connected by Wi-Fi", timeout: 60) { try await transport() == "localNetwork" }
        #expect(try await E2E.refusal("tap -x 200 -y 400").code == "device_not_wired")
        #expect(try await E2E.refusal("tap '#record-me'").code == "device_not_wired")
        try ask("Connect the cable again.")
        try await E2E.waitUntil("the device is connected by cable", timeout: 60) { try await transport() == "wired" }
        #expect(try await E2E.touches().filter { $0.phase == "down" }.count == 1)
        // The helper from before must reach the device, or be replaced.
        try await E2E.run("tap -x 200 -y 400")
        try await E2E.requireTaps(at: [CGPoint(x: 200, y: 300), CGPoint(x: 200, y: 400)])
    }

    /// Restarts the device, so it has an option of its own, and never touches
    /// an iPhone: that is often the phone that somebody uses.
    @Test("after a restart of an iPad a new helper sends the tap", .enabled(if: isDeviceRestartAllowed))
    func restartedDevice() async throws {
        // Asks the device, because the environment can be set by hand.
        struct Details: Decodable {
            struct Result: Decodable { let properties: Properties }
            struct Properties: Decodable { let hardware: Hardware }
            struct Hardware: Decodable { let deviceType: String }
            let result: Result
        }
        let details = try await E2E.devicectl("device info details --json-output -")
        let type = try JSONDecoder().decode(Details.self, from: Data(details.utf8)).result.properties.hardware.deviceType
        try #require(type == "iPad", "This test restarts the device, so it runs only on an iPad.")
        try await E2E.launch()
        try await E2E.run("tap -x 200 -y 300")
        let helper = try await E2E.helperPIDs()
        try #require(helper.count == 1)
        try ask("The iPad restarts now. Keep the cable connected. Unlock it when it shows the Lock Screen.")
        try await E2E.devicectl("device reboot")
        // The device can still answer for some seconds.
        try await Task.sleep(for: .seconds(15))
        try await E2E.waitUntil("the device is unlocked and opens the Playground", timeout: 300) {
            guard try await transport() == "wired", try await !isLocked() else { return false }
            try await E2E.launch()
            return true
        }
        try await E2E.run("tap -x 200 -y 500")
        try await E2E.requireTaps(at: [CGPoint(x: 200, y: 500)])
        #expect(try await E2E.helperPIDs().count == 1)
        #expect(try await E2E.helperPIDs() != helper)
    }
}
