// SPDX-License-Identifier: Apache-2.0
import FBSimulatorControl
import Foundation
@testable import iOSSimBackend
import SimUseCore
import Testing

@Suite("HID delivery failures")
@MainActor
struct HIDPerformRecoveryTests {
    @Test("Indigo can report a dead port after delivering the first key")
    func lateAcknowledgement() async {
        var delivered = [Int]()
        var invalidations = 0
        let receipt = NSError(domain: "SimulatorKit", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Mach port invalid, device disconnected"
        ])
        await #expect {
            try await HIDPerformRecovery.perform(interrupted: { false }) {
                delivered.append(4)
                // The second key fails after the first has taken effect.
                throw receipt
            } invalidate: { invalidations += 1 }
        } throws: { ($0 as NSError) === receipt }
        #expect(delivered == [4])
        #expect(invalidations == 1)
    }

    @Test("a DTUHID interruption after down cannot turn into success on up")
    func interruptedTap() async {
        var interruptions = 0
        var invalidations = 0
        var events = [String]()
        await #expect {
            try await HIDPerformRecovery.perform(interrupted: { interruptions != 0 }) {
                events.append("down")
                interruptions += 1
                events.append("up")
            } invalidate: { invalidations += 1 }
        } throws: { error in
            error.localizedDescription.contains("Delivery is unknown") && DaemonErrorKind.classify(error) == .other
        }
        #expect(events == ["down", "up"])
        #expect(invalidations == 1)
    }

    @Test("an interrupted session cannot start another send")
    func alreadyInterrupted() async {
        var invalidations = 0
        await #expect(throws: CLIError.self) {
            try await HIDPerformRecovery.perform(interrupted: { true }) {
                Issue.record("sent on an interrupted connection")
            } invalidate: { invalidations += 1 }
        }
        #expect(invalidations == 1)
    }

    @Test("neither a nested failure nor a boot error replays the input")
    func failedSend() async {
        let errors: [any Error] = [
            SimulatorHIDError.cleanupFailed(cause: SimulatorHIDError.dtuhidGestureInterrupted, failures: [SimulatorHIDError.clientDisposed]),
            SimulatorHIDError.machSendTimedOut(port: 7, timeoutMs: 100, detail: "invalid destination port"),
            SimulatorHIDError.clientDisposed,
            CLIError(errorDescription: "Cannot complete input as it is not booted"),
        ]
        for failure in errors {
            var sends = 0
            var invalidations = 0
            await #expect {
                try await HIDPerformRecovery.perform(interrupted: { false }) {
                    sends += 1
                    throw failure
                } invalidate: { invalidations += 1 }
            } throws: { DaemonErrorKind.classify($0) != .transientBooting }
            #expect(sends == 1)
            #expect(invalidations == 1)
        }
    }

    @Test("a successful send keeps the session")
    func success() async throws {
        var sends = 0
        try await HIDPerformRecovery.perform(interrupted: { false }) {
            sends += 1
        } invalidate: { Issue.record("discarded a healthy session") }
        #expect(sends == 1)
    }
}
