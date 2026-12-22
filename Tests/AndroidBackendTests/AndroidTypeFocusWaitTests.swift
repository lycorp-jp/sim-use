// SPDX-License-Identifier: Apache-2.0
@testable import AndroidBackend
import Foundation
import Testing

/// `type` sent right after a tap can reach the bridge before the tapped
/// field has input focus. These tests pin the wait: retry on
/// `no_focused_input` within a budget, never on anything else.
struct AndroidTypeFocusWaitTests {
    private static let noFocus = BridgeError.applicationError(status: "error", code: "no_focused_input", message: nil)

    /// A clock that only advances when the code under test sleeps.
    private final class Clock {
        var time = Date(timeIntervalSince1970: 0)
        var sleeps: [TimeInterval] = []
        func sleep(_ interval: TimeInterval) {
            sleeps.append(interval)
            time.addTimeInterval(interval)
        }
    }

    @Test("Retries until the field takes focus")
    func retriesUntilFocused() throws {
        let clock = Clock()
        var attempts = 0
        try AndroidTypeCommand.waitingForFocusedInput(timeout: 3, pollInterval: 0.2, now: { clock.time }, sleep: clock.sleep) {
            attempts += 1
            if attempts < 3 { throw Self.noFocus }
        }
        #expect(attempts == 3)
        #expect(clock.sleeps == [0.2, 0.2])
    }

    @Test("Does not wait when the field already has focus")
    func succeedsAtOnce() throws {
        let clock = Clock()
        var attempts = 0
        try AndroidTypeCommand.waitingForFocusedInput(now: { clock.time }, sleep: clock.sleep) { attempts += 1 }
        #expect(attempts == 1)
        #expect(clock.sleeps.isEmpty)
    }

    @Test("Gives up after the budget with an actionable message")
    func givesUpAfterBudget() {
        let clock = Clock()
        var attempts = 0
        do {
            try AndroidTypeCommand.waitingForFocusedInput(timeout: 1, pollInterval: 0.25, now: { clock.time }, sleep: clock.sleep) {
                attempts += 1
                throw Self.noFocus
            }
            Issue.record("expected no_focused_input")
        } catch BridgeError.applicationError(_, let code, let message) {
            #expect(code == "no_focused_input")
            #expect(message?.contains("sim-use tap") == true)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(attempts == 5)
        #expect(clock.time.timeIntervalSince1970 == 1)
    }

    @Test("Other bridge errors are not retried")
    func otherErrorsPassThrough() {
        let clock = Clock()
        var attempts = 0
        #expect(throws: BridgeError.self) {
            try AndroidTypeCommand.waitingForFocusedInput(now: { clock.time }, sleep: clock.sleep) {
                attempts += 1
                throw BridgeError.timeout
            }
        }
        #expect(attempts == 1)
        #expect(clock.sleeps.isEmpty)
    }
}
