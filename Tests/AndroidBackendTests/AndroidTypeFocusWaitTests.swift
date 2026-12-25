// SPDX-License-Identifier: Apache-2.0
@testable import AndroidBackend
import Foundation
import Testing

/// `type` sent right after a tap can reach the bridge before the tapped
/// field is ready for text. These tests pin the wait: retry only on the
/// two "field not ready" codes, and never start an attempt after the
/// deadline.
struct AndroidTypeFocusWaitTests {
    private static func bridgeError(_ code: String) -> BridgeError {
        .applicationError(status: "error", code: code, message: nil)
    }

    /// A clock that only advances when the code under test sleeps.
    private final class Clock {
        var uptime: TimeInterval = 100
        var sleeps: [TimeInterval] = []
        var overshoot: TimeInterval = 0
        func sleep(_ interval: TimeInterval) {
            sleeps.append(interval)
            uptime += interval + overshoot
        }
    }

    private func run(
        _ clock: Clock,
        timeout: TimeInterval = 5,
        pollInterval: TimeInterval = 0.2,
        _ attempt: () throws -> Void
    ) throws {
        try AndroidTypeCommand.waitingForFocusedInput(
            timeout: timeout, pollInterval: pollInterval,
            uptime: { clock.uptime }, sleep: clock.sleep, attempt
        )
    }

    private func code(of body: () throws -> Void) -> String? {
        do {
            try body()
            Issue.record("expected an error")
        } catch BridgeError.applicationError(_, let code, _) {
            return code
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        return nil
    }

    @Test("Does not wait when the field already has focus")
    func succeedsAtOnce() throws {
        let clock = Clock()
        var attempts = 0
        try run(clock) { attempts += 1 }
        #expect(attempts == 1)
        #expect(clock.sleeps.isEmpty)
    }

    @Test("Retries until the field takes focus")
    func retriesUntilFocused() throws {
        let clock = Clock()
        var attempts = 0
        try run(clock) {
            attempts += 1
            if clock.uptime < 100.5 { throw Self.bridgeError("no_focused_input") }
        }
        #expect(attempts == 4)
        #expect(clock.sleeps == [0.2, 0.2, 0.2])
    }

    @Test("A field that refuses the text while it settles is retried")
    func retriesWhileFieldSettles() throws {
        let clock = Clock()
        var attempts = 0
        try run(clock) {
            attempts += 1
            if clock.uptime < 100.2 { throw Self.bridgeError("no_focused_input") }
            if clock.uptime < 100.6 { throw Self.bridgeError("input_rejected") }
        }
        #expect(attempts == 4)
    }

    @Test("A field that keeps refusing the text fails with input_rejected")
    func rejectedUntilDeadline() {
        let clock = Clock()
        let code = code {
            try run(clock, timeout: 1) { throw Self.bridgeError("input_rejected") }
        }
        #expect(code == "input_rejected")
        #expect(abs(clock.uptime - 101) < 1e-9)
    }

    @Test("Gives up at the deadline; the last sleep is clipped to the budget")
    func givesUpAtDeadline() {
        let clock = Clock()
        var attempts = 0
        let code = code {
            try run(clock, timeout: 1, pollInterval: 0.3) {
                attempts += 1
                throw Self.bridgeError("no_focused_input")
            }
        }
        #expect(code == "no_focused_input")
        #expect(clock.sleeps.count == 4)
        #expect(abs(clock.sleeps.reduce(0, +) - 1) < 1e-9)
        #expect(attempts == 5)
    }

    @Test("No attempt starts after the deadline, even one that would succeed")
    func noAttemptAfterDeadline() {
        let clock = Clock()
        clock.overshoot = 0.1
        var attemptTimes: [TimeInterval] = []
        let code = code {
            try run(clock, timeout: 1, pollInterval: 0.2) {
                attemptTimes.append(clock.uptime)
                // Focus arrives only once the deadline (101) has passed.
                if clock.uptime <= 101 { throw Self.bridgeError("no_focused_input") }
            }
        }
        #expect(code == "no_focused_input")
        #expect(attemptTimes.allSatisfy { $0 <= 101 })
        #expect(clock.uptime > 101)
    }

    @Test("Other bridge errors are not retried")
    func otherErrorsPassThrough() {
        let clock = Clock()
        var attempts = 0
        #expect(throws: BridgeError.self) {
            try run(clock) {
                attempts += 1
                throw BridgeError.timeout
            }
        }
        #expect(attempts == 1)
        #expect(clock.sleeps.isEmpty)
    }

    @Test("Bare bridge codes become actionable messages")
    func friendlierMessages() {
        for (code, needle) in [("no_focused_input", "sim-use tap"), ("input_rejected", "kept refusing")] {
            guard case BridgeError.applicationError(_, let mapped, let message) = AndroidTypeCommand.friendlier(Self.bridgeError(code)) else {
                Issue.record("expected applicationError")
                continue
            }
            #expect(message?.contains("sim-use paste") == false)
            #expect(mapped == code)
            #expect(message?.contains(needle) == true)
            if code == "no_focused_input" {
                #expect(message?.contains("sim-use ui --device <serial>") == true)
                #expect(message?.contains("sim-use tap @N --device <serial>") == true)
                #expect(message?.contains("sim-use type --stdin --device <serial>") == true)
            }
        }
    }
}
