// SPDX-License-Identifier: Apache-2.0
import Foundation

extension SimUseExecutableCommand {
    /// Daemon-side execute: runs the command's side-effecting work and
    /// returns the pre-encoded `DaemonSuccessResponse` bytes. Kept on the
    /// protocol so dispatch code can call it through `any SimUseExecutableCommand`
    /// without knowing the concrete `ExecutionResult` type.
    ///
    /// Mutating because deferred-argument resolution (e.g. picking the
    /// booted simulator's UDID) writes into the parsed instance before
    /// `execute()` can read it. The client-side `run()` extension
    /// performs the same step before dispatch; running it again here
    /// is idempotent for explicit `--udid` invocations and necessary
    /// when the daemon happens to dispatch a command that came in
    /// without the resolved value baked in.
    public mutating func executeAsDaemonResponse(
        id: String?, processAdvisory: ProcessAdvisory? = nil, stats: OperationStats? = nil,
        homePackage: (@Sendable () -> String?)? = nil
    ) async throws -> Data {
        try resolveDeferredArguments()
        let command = self
        // New events always take precedence. JSON carries the full tracker state.
        let reminder = processAdvisory.flatMap {
            $0.events.isEmpty && !$0.pending.isEmpty && !jsonOutput ? ProcessReminder() : nil
        }
        let keyguard = CommandKeyguard()
        let result = try await ProcessReminder.$current.withValue(reminder) {
            try await CommandKeyguard.$current.withValue(keyguard) {
                try await OperationStats.$current.withValue(stats) { try await command.execute() }
            }
        }
        let visible = processAdvisory.map { advisory in
            reminder?.visible(advisory, result: result, homePackage: { homePackage?() }) ?? advisory
        }
        var envelope = DaemonSuccessResponse(
            id: id,
            data: result,
            processAdvisory: visible,
            advisory: (result as? CommandAdvisoryProviding)?.commandAdvisory,
            stats: stats?.report
        )
        envelope.keyguard = keyguard.notice
        let encoder = JSONEncoder()
        encoder.userInfo[.simUseDaemonResponse] = true
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(envelope)
    }
}
