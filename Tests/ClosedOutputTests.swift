// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

/// Runs the built CLI with a reader that has gone, as in
/// `sim-use ui --json | jq '.data['`.
enum ClosedOutput {
    /// The exit code, 128 + the signal for a crash, and what stderr got.
    static func run(
        _ arguments: [String], closingStandardError: Bool = false, environment: [String: String] = [:]
    ) async throws -> (code: Int32, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: try TestHelpers.getSimUsePath())
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let closed = Pipe(), errors = Pipe()
        try closed.fileHandleForReading.close()
        process.standardOutput = closed
        process.standardError = closingStandardError ? closed : errors
        try process.run()
        try errors.fileHandleForWriting.close()
        let stderr = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus, stderr)
    }
}

@Suite("Closed output")
struct ClosedOutputTests {
    @Test("a command that succeeds exits with 0", arguments: [["daemon", "status"], ["daemon", "status", "--json"]])
    func success(arguments: [String]) async throws {
        let result = try await ClosedOutput.run(arguments)
        #expect(result.code == 0)
        #expect(result.stderr.isEmpty)
    }

    @Test("a command that fails exits with 1", arguments: [false, true])
    func failure(json: Bool) async throws {
        // No such simulator. Without the daemon, as one that starts for this id would stay.
        let arguments = ["ui", "--device", "00000000-0000-0000-0000-000000000000"] + (json ? ["--json"] : [])
        let result = try await ClosedOutput.run(
            arguments, closingStandardError: true, environment: ["SIM_USE_NO_DAEMON": "1"])
        #expect(result.code == 1)
    }

    @Test("a verb that needs the ios namespace exits with 64", arguments: ["batch", "key"])
    func movedVerb(verb: String) async throws {
        let result = try await ClosedOutput.run([verb], closingStandardError: true)
        #expect(result.code == 64)
    }
}
