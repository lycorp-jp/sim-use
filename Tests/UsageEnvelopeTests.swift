// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

/// Runs the built CLI: the envelope of a usage error comes from the entry point.
@Suite("Usage error envelope")
struct UsageEnvelopeTests {
    private struct Result {
        let code: Int32, stdout: String, stderr: String
    }

    /// Not on the cooperative pool: the reads block until the CLI exits.
    private func run(_ arguments: [String], environment: [String: String] = [:]) async throws -> Result {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Swift.Result { try Self.runBlocking(arguments, environment: environment) })
            }
        }
    }

    private static func runBlocking(_ arguments: [String], environment: [String: String]) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: try TestHelpers.getSimUsePath())
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let output = Pipe(), errors = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let stdout = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let stderr = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return Result(code: process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    @Test("--json gives one envelope line, the usage text and exit code 64", arguments: [
        // The surfaces of GitHub #125
        (["ios", "describe-ui", "--max-probes=-1", "--json"], "--max-probes must be non-negative.", "sim-use ios describe-ui"),
        (["ios", "tap", "--json"], "Either provide", "sim-use ios tap"),
        (["tap", "@1", "--id", "x", "--json"], "Alias '@1' cannot be combined with --id.", "sim-use tap"),
        (["android", "swipe", "--json"], "Specify swipe coordinates", "sim-use android swipe"),
        (["ios-device", "ui", "--concurrency", "0", "--json"], "--concurrency must be greater than zero", "sim-use ios-device ui"),
        // Errors of the parser itself
        (["devices", "--json", "--bad"], "Unknown option '--bad'", "sim-use devices"),
        (["tap", "--json", "--label"], "Missing value for '--label", "sim-use tap"),
        (["swipe", "--start-x", "abc", "--json"], "The value 'abc' is invalid", "sim-use swipe"),
        // The only verb that refuses --json. No video has been written yet.
        (["stream-video", "--json"], "--json is not available on stream-video", "sim-use stream-video"),
        // Never gets to the parser
        (["batch", "--json"], "Did you mean `sim-use ios batch`?", "sim-use ios batch --json"),
        (["key", "256", "--json"], "Keycode must be between 0 and 255.", "sim-use key"),
        (["key-sequence", "--keycodes", "4,,5", "--json"], "valid integers", "sim-use key-sequence"),
        (["key-combo", "--modifiers", "224", "--key", "256", "--json"], "between 0 and 255", "sim-use key-combo"),
    ])
    func envelope(arguments: [String], error: String, hint: String) async throws {
        try check(await run(arguments), error: error, hint: hint)
    }

    private func check(_ result: Result, error: String, hint: String) throws {
        #expect(result.code == 64)
        #expect(result.stderr.hasPrefix("Error: "))
        #expect(result.stdout.hasSuffix("}\n"))
        #expect(result.stdout.filter { $0 == "\n" }.count == 1)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        #expect(Set(json.keys) == ["ok", "error", "hint", "usage"])
        #expect(json["ok"] as? Bool == false)
        #expect(json["usage"] as? Bool == true)
        #expect((json["error"] as? String)?.contains(error) == true)
        #expect((json["hint"] as? String)?.contains(hint) == true)
    }

    // The parser says "Unknown option '--json'" for all of these.
    @Test("the envelope gives the mistake to correct, not the unknown --json", arguments: [
        (["no-such-command", "--json"], "Unexpected argument 'no-such-command'", "sim-use <subcommand>"),
        (["android", "--json", "no-such-command"], "Unexpected argument 'no-such-command'", "sim-use android <subcommand>"),
        (["--json", "devices", "--nope"], "Unknown option '--nope'", "sim-use devices"),
        (["--json", "devices"], "`--json` must come after the command", "sim-use ui --json"),
        (["ios", "--json", "tap", "@1"], "`--json` must come after the command", "sim-use ui --json"),
        (["--json"], "`--json` needs a command", "sim-use <subcommand>"),
        (["ios", "--json"], "`--json` needs a command", "sim-use ios <subcommand>"),
        // This command really has no --json. The device is given, so that the
        // result does not depend on a simulator that is booted.
        (["daemon", "start", "--device", "none", "--json"], "Unknown option '--json'", "sim-use daemon start"),
    ])
    func misplacedJSON(arguments: [String], error: String, hint: String) async throws {
        let result = try await run(arguments)
        try check(result, error: error, hint: hint)
        #expect(result.stderr.hasPrefix("Error: Unknown option '--json'"))
    }

    /// `daemon start` looks for the device in `validate()`. Both variables
    /// make that fail on every machine.
    @Test("a device that is not found while parsing is no usage error")
    func deviceNotFound() async throws {
        let noDevice = ["SIM_USE_DEVICE": "a", "SIM_USE_UDID": "b"]
        let result = try await run(["daemon", "start", "--json"], environment: noDevice)
        #expect(result.code == 1)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        #expect(Set(json.keys) == ["ok", "error"])
        let error = try #require(json["error"] as? String)
        #expect(error.hasPrefix("Both SIM_USE_DEVICE and SIM_USE_UDID are set."))
        #expect(result.stderr == "Error: \(error)\n")

        // The parser refuses this one, so the device is not what to correct.
        let misplaced = try await run(["--json", "daemon", "start"], environment: noDevice)
        try check(misplaced, error: "Unknown option '--json'", hint: "sim-use")
    }

    @Test("without a request for JSON, stdout stays empty and stderr is the same", arguments: [
        (["tap", "@1", "--id", "x"], []),
        // After the terminator it is text to type.
        (["type", "--bad"], ["--", "--json"]),
    ])
    func plainText(arguments: [String], rest: [String]) async throws {
        let plain = try await run(arguments + rest)
        #expect(plain.code == 64)
        #expect(plain.stdout.isEmpty)
        let json = try await run(arguments + ["--json"] + rest)
        #expect(json.stderr == plain.stderr)
    }

    @Test("--help and --version stay plain text", arguments: ["--help", "--version"])
    func cleanExit(flag: String) async throws {
        let result = try await run(["tap", "--json", flag])
        #expect(result.code == 0)
        #expect(!result.stdout.isEmpty && !result.stdout.hasPrefix("{"))
        #expect(result.stderr.isEmpty)
    }

    @Test("a mistake that run() finds keeps its one envelope, without usage")
    func runtimeError() async throws {
        let result = try await run(["init", "--json"])
        #expect(result.code == 1)
        #expect(result.stderr.isEmpty)
        #expect(result.stdout.filter { $0 == "\n" }.count == 1)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        #expect(Set(json.keys) == ["ok", "error"])
    }
}
