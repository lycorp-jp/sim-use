// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

@Suite("Wait Command Tests", .serialized, .enabled(if: isE2EEnabled))
struct WaitTests {
    private func setup() async throws -> String {
        let udid = try TestHelpers.requireSimulatorUDID()
        try await TestHelpers.launchPlaygroundApp(to: "batch-test", simulatorUDID: udid)
        return udid
    }

    @Test("wait finds an element that appears after the command started")
    func findsDelayedElement() async throws {
        let udid = try await setup()
        _ = try await TestHelpers.runSimUseCommand("tap --label 'Trigger Delayed Element'", simulatorUDID: udid)
        let result = try await TestHelpers.runSimUseCommand("wait --label 'Delayed Target' --timeout 8", simulatorUDID: udid)
        #expect(result.output.contains("found Button \"Delayed Target\""))
    }

    @Test("wait fails with the last screen when the element never appears")
    func timesOut() async throws {
        let udid = try await setup()
        let result = try await TestHelpers.runSimUseCommandAllowFailure(
            "wait --label 'No Such Element' --timeout 1.5", simulatorUDID: udid
        )
        #expect(result.exitCode != 0)
        #expect(result.output.contains("no element matched --label 'No Such Element'"))
        #expect(result.output.contains("Nothing was sent to the device"))
    }

    @Test("absent returns when nothing matches")
    func absent() async throws {
        let udid = try await setup()
        let result = try await TestHelpers.runSimUseCommand("wait --label 'No Such Element' --absent", simulatorUDID: udid)
        #expect(result.output.contains("gone after"))
    }

    @Test("stable reads the resting screen at least twice")
    func stable() async throws {
        let udid = try await setup()
        let result = try await TestHelpers.runSimUseCommand("wait --stable --json --timeout 10", simulatorUDID: udid)
        #expect(result.output.contains("\"condition\":\"stable\""))
        #expect(!result.output.contains("\"reads\":1,") && !result.output.contains("\"reads\":1}"))
    }

    @Test("wait leaves the @N numbers of the last ui in place")
    func keepsAliasCache() async throws {
        let udid = try await setup()
        _ = try await TestHelpers.runSimUseCommand("ui", simulatorUDID: udid)
        let cache = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".sim-use/\(udid)/last-outline.json")
        let before = try Data(contentsOf: cache)
        _ = try await TestHelpers.runSimUseCommand("wait --label 'Trigger Delayed Element'", simulatorUDID: udid)
        #expect(try Data(contentsOf: cache) == before)
    }
}
