// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import SimUseCore
import Testing

/// Runs the program itself. A link of its code into the test bundle would
/// load CoreDevice into the tests.
@Suite("Device input helper", .serialized)
struct DeviceInputHelperTests {
    private func run(_ arguments: String) async throws -> (reply: DeviceInputReply, exitCode: Int32) {
        let helper = URL(fileURLWithPath: try TestHelpers.getSimUsePath())
            .deletingLastPathComponent().appendingPathComponent("sim-use-device-input").path
        let result = try await CommandRunner.run("'\(helper)' \(arguments)", allowFailure: true)
        return (try JSONDecoder().decode(DeviceInputReply.self, from: Data(result.output.utf8)), result.exitCode)
    }

    @Test("the version of the shared module is accepted")
    func sameBuild() async throws {
        let version = DeviceInputProtocol.version
        let result = try await run("'\(version)' version")
        #expect(result.exitCode == 0)
        #expect(result.reply.ok)
        #expect(result.reply.version == version)
    }

    @Test("a different sim-use is refused before the command runs", arguments: ["version", "check", "send {}", "unknown"])
    func otherBuild(command: String) async throws {
        let result = try await run("0.0.0-other \(command)")
        #expect(result.exitCode == 78)
        #expect(result.reply.failure?.code == .versionMismatch)
        let message = try #require(result.reply.failure?.message)
        #expect(message.contains("0.0.0-other"))
        #expect(message.contains(result.reply.version))
    }

    @Test("check tells what this Mac lacks")
    func check() async throws {
        let result = try await run("'\(DeviceInputProtocol.version)' check")
        // Both results are valid: the answer depends on the Mac that runs the tests.
        #expect(result.exitCode == (result.reply.ok ? 0 : 1))
        if !result.reply.ok {
            #expect(result.reply.failure?.code == .unsupportedHost)
            #expect(result.reply.failure?.message.isEmpty == false)
        }
    }

    @Test("wrong arguments are a usage error", arguments: ["", "1", "'\(DeviceInputProtocol.version)' version extra", "'\(DeviceInputProtocol.version)' send nonsense"])
    func usage(arguments: String) async throws {
        let result = try await run(arguments)
        #expect(result.exitCode == 64)
        #expect(result.reply.failure?.code == .usage)
    }

    /// No such device exists, so the helper always refuses, but only after it
    /// accepted the version and the request of sim-use.
    @Test("sim-use and the helper beside it understand each other", arguments: [
        "tap -x 10 -y 20", "long-press --point 10,20", "swipe --from 10,20 --to 30,40", "button home",
    ])
    func handshake(command: String) async throws {
        let simUse = try TestHelpers.getSimUsePath()
        let result = try await CommandRunner.run(
            "'\(simUse)' \(command) --json --device 00008140-0000000000000000 2>/dev/null", allowFailure: true, timeout: 60)
        struct Failure: Decodable { let code: String? }
        let code = try JSONDecoder().decode(Failure.self, from: Data(result.output.utf8)).code
        #expect(result.exitCode == 1)
        // The first one is the answer of a Mac that has no suitable CoreDevice.
        #expect(["unsupported_host", "input_failed", "device_unreadable"].contains(code), "\(result.output)")
        // A process that could not send anything does not stay.
        if case .probablyAlive(let pid) = DaemonPaths(udid: "00008140-0000000000000000").filesystemLiveness() {
            Issue.record("the helper \(pid) still runs")
        }
    }
}
