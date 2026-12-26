// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore
import Testing

/// `tap --expect` on the simulator. How many taps were sent is counted by the app.
@Suite("Tap With Expected Result Tests", .serialized, .enabled(if: isE2EEnabled))
struct TapExpectTests {
    private func tap(_ arguments: String) async throws -> ShellOutput {
        try await TestHelpers.runSimUseCommandAllowFailure("tap \(arguments)", simulatorUDID: defaultSimulatorUDID)
    }

    private func tapCount() async throws -> String? {
        UIStateParser.findElementContainingLabel(in: try await TestHelpers.getUIState(), containing: "Tap Count:")?.label
    }

    /// The process ID of the daemon, and the number of `tap` requests in its log.
    /// A new daemon appends to the same log.
    private func daemon() throws -> (pid: pid_t?, taps: Int) {
        let paths = DaemonPaths(udid: try #require(defaultSimulatorUDID))
        let log = try String(contentsOf: paths.logfileURL, encoding: .utf8)
        return (paths.readPidfile(), log.components(separatedBy: "dispatching cmd=tap ").count - 1)
    }

    @Test("a result that comes after three seconds is confirmed, and its number can be used")
    func confirmsLateResult() async throws {
        let udid = try #require(defaultSimulatorUDID)
        try await TestHelpers.launchPlaygroundApp(to: "batch-test")
        try await TestHelpers.runSimUseCommand("ui", simulatorUDID: udid)
        let result = try await tap("--label 'Trigger Delayed Element' --expect 'Delayed Target'")
        #expect(result.exitCode == 0, "Output: \(result.output)")
        #expect(result.output.contains("confirmed: Button \"Delayed Target\" appeared after "), "Output: \(result.output)")
        let target = try #require(try OutlineCache.read(udid: udid).entries.first { $0.label == "Delayed Target" })
        #expect(result.output.contains("\n+ @\(target.aliases.at) "), "Output: \(result.output)")
        let next = try await tap("@\(target.aliases.at) --expect-label-contains 'target tapped'")
        #expect(next.exitCode == 0, "Output: \(next.output)")
    }

    @Test("a page change is confirmed when the element of the old page is gone")
    func confirmsPageChange() async throws {
        try await TestHelpers.launchPlaygroundApp(to: "tap-test")
        let result = try await tap("--id BackButton --expect-gone 'Tap Count: 0' --json")
        #expect(result.exitCode == 0, "Output: \(result.output)")
        #expect(result.output.contains("\"expect\":{\"gone\":{"), "Output: \(result.output)")
        #expect(try await tapCount() == nil)
    }

    @Test("a result that does not come fails, says that the tap was sent, and sends one tap")
    func reportsMissingResult() async throws {
        try await TestHelpers.launchPlaygroundApp(to: "tap-test")
        let before = try daemon()
        let result = try await tap("-x 200 -y 400 --expect 'Order placed' --expect-timeout 2")
        #expect(result.exitCode == 1)
        #expect(try daemon() == (before.pid, before.taps + 1))
        #expect(result.output.contains("✓ Tap at (200.0, 400.0)"), "Output: \(result.output)")
        #expect(result.output.contains("Error: The action was sent once, but in 2s no element matched"), "Output: \(result.output)")
        #expect(result.output.contains("Hint: "), "Output: \(result.output)")
        #expect(try await tapCount() == "Tap Count: 1")

        let json = try await tap("-x 200 -y 400 --expect 'Order placed' --expect-timeout 1 --json")
        #expect(json.exitCode == 1)
        #expect(json.output.contains("\"ok\":false"), "Output: \(json.output)")
        #expect(json.output.contains("\"sent\":true"), "Output: \(json.output)")
        #expect(json.output.contains("\"settle\":{"), "Output: \(json.output)")
        #expect(try await tapCount() == "Tap Count: 2")
    }

    @Test("a result that cannot prove anything sends no tap and leaves the numbers as they are", arguments: [
        "--expect 'Tap Count: 0'", "--expect-gone 'Order placed'",
    ])
    func refusesUselessExpectation(expectation: String) async throws {
        let udid = try #require(defaultSimulatorUDID)
        try await TestHelpers.launchPlaygroundApp(to: "tap-test")
        try await TestHelpers.runSimUseCommand("ui", simulatorUDID: udid)
        let table = try OutlineCache.read(udid: udid)
        let before = try daemon()
        let result = try await tap("-x 200 -y 400 \(expectation) --json")
        #expect(result.exitCode == 1)
        #expect(try daemon() == (before.pid, before.taps + 1))
        #expect(result.output.contains("\"sent\":false"), "Output: \(result.output)")
        #expect(result.output.contains("Nothing was sent."), "Output: \(result.output)")
        #expect(try OutlineCache.read(udid: udid) == table)
        #expect(try await tapCount() == "Tap Count: 0")
    }

    // Only the deeper tree has "Week". The page stays the same after a tap.
    @Test("an element of the deeper tree is not gone because the last ui did not read that tree")
    func deepElementIsNotGone() async throws {
        let udid = try #require(defaultSimulatorUDID)
        try await TestHelpers.launchPlaygroundApp(to: "baseline-dense-controls")
        let ui = try await TestHelpers.runSimUseCommand("ui --deep-read off", simulatorUDID: udid)
        #expect(!ui.output.contains("\"Week\""))
        let result = try await tap("--label Week --deep-read on --expect-gone Week --expect-timeout 2")
        #expect(result.exitCode == 1, "Output: \(result.output)")
        #expect(result.output.contains("did not go away for good"), "Output: \(result.output)")
    }

    // The home page has no sign of a deeper tree, so `auto` does not read it there.
    @Test("an element of the deeper tree is gone after a change to a page without that tree")
    func deepElementIsGone() async throws {
        let udid = try #require(defaultSimulatorUDID)
        try await TestHelpers.launchPlaygroundApp(to: "baseline-dense-controls")
        let ui = try await TestHelpers.runSimUseCommand("ui", simulatorUDID: udid)
        #expect(ui.output.contains("\"Week\""))
        let result = try await tap("--id BackButton --expect-gone Week")
        #expect(result.exitCode == 0, "Output: \(result.output)")
        #expect(result.output.contains("\"Week\" went away after "), "Output: \(result.output)")
    }

    @Test("the read before the tap does not give a number to the element that took the place")
    func numberKeepsItsElement() async throws {
        let udid = try #require(defaultSimulatorUDID)
        try await TestHelpers.launchPlaygroundApp(to: "baseline-reorder")
        let events = try await self.events(udid: udid)
        try? FileManager.default.removeItem(at: events)
        try await TestHelpers.runSimUseCommand("ui", simulatorUDID: udid)
        let first = try #require(try OutlineCache.read(udid: udid).entries.first { $0.uniqueId == "save-first" })
        _ = try await CommandRunner.run("xcrun simctl spawn \(udid) notifyutil -p com.cameroncooke.SimUsePlayground.baseline")
        try await Task.sleep(nanoseconds: 500_000_000)

        let result = try await tap("@\(first.aliases.at) --expect 'Order placed' --expect-timeout 1")
        #expect(result.output.contains("The action was sent once"), "Output: \(result.output)")
        #expect(try touched(events) == ["save-first"])

        // The same number after its element went away. Not with the helper
        // that opens a screen: it runs `ui`, which gives new numbers.
        try await TestHelpers.runSimUseCommand("tap --id BackButton --no-wait", simulatorUDID: udid)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let gone = try await tap("@\(first.aliases.at) --expect 'Order placed' --expect-timeout 1")
        #expect(gone.exitCode == 1)
        #expect(gone.output.contains("Cannot verify numbered target"), "Output: \(gone.output)")
        #expect(try touched(events) == ["save-first"])
    }

    /// The file with the touches that the scene received.
    private func events(udid: String) async throws -> URL {
        let data = try await CommandRunner.run("xcrun simctl get_app_container \(udid) com.cameroncooke.SimUsePlayground data")
        return URL(fileURLWithPath: data.output.trimmingCharacters(in: .whitespacesAndNewlines))
            .appending(path: "Documents/baseline/reorder/events.jsonl")
    }

    private func touched(_ events: URL) throws -> [String?] {
        struct Event: Decodable { let id: String? }
        return try String(contentsOf: events, encoding: .utf8).split(separator: "\n")
            .map { try JSONDecoder().decode(Event.self, from: Data($0.utf8)).id }
    }
}
