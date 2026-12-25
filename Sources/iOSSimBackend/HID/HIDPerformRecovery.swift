// SPDX-License-Identifier: Apache-2.0
import SimUseCore

/// Indigo reports delivery errors after the entire sequence. Even a dead
/// port cannot prove that no earlier key reached the app. DTUHID can lose
/// the guest's contact state and reconnect without a send error.
@MainActor
enum HIDPerformRecovery {
    static func perform(
        interrupted: () -> Bool,
        send: () async throws -> Void,
        invalidate: () -> Void
    ) async throws {
        do {
            guard !interrupted() else { throw interruptedInput }
            try await send()
            guard !interrupted() else { throw interruptedInput }
        } catch {
            let lostConnection = interrupted()
            invalidate()
            if lostConnection { throw interruptedInput }
            // Do not let a nested boot error replay the request in the daemon client.
            if DaemonErrorKind.classify(error) == .transientBooting {
                throw CLIError(errorDescription: "The simulator became unavailable during input. Delivery is unknown. Check `sim-use ui` before sending more input.")
            }
            throw error
        }
    }

    private static var interruptedInput: CLIError {
        CLIError(errorDescription: "The DTUHID connection was interrupted. Delivery is unknown. Check `sim-use ui` before sending more input.")
    }
}
