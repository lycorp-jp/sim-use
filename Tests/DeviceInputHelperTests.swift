// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

/// Runs the program itself. A link of its code into the test bundle would
/// load CoreDevice into the tests.
@Suite("Device input helper")
struct DeviceInputHelperTests {
    private struct Reply: Decodable {
        let ok: Bool
        let version: String
        let code: String?
        let message: String?
    }

    private func run(_ arguments: String) async throws -> (reply: Reply, exitCode: Int32) {
        let helper = URL(fileURLWithPath: try TestHelpers.getSimUsePath())
            .deletingLastPathComponent().appendingPathComponent("sim-use-device-input").path
        let result = try await CommandRunner.run("'\(helper)' \(arguments)", allowFailure: true)
        return (try JSONDecoder().decode(Reply.self, from: Data(result.output.utf8)), result.exitCode)
    }

    private func simUseVersion() async throws -> String {
        try await CommandRunner.run("'\(TestHelpers.getSimUsePath())' --version").output
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test("both programs of one build have the same version")
    func sameBuild() async throws {
        let version = try await simUseVersion()
        let result = try await run("'\(version)' version")
        #expect(result.exitCode == 0)
        #expect(result.reply.ok)
        #expect(result.reply.version == version)
    }

    @Test("a different sim-use is refused before the command runs", arguments: ["version", "check", "unknown"])
    func otherBuild(command: String) async throws {
        let result = try await run("0.0.0-other \(command)")
        #expect(result.exitCode == 78)
        #expect(result.reply.code == "version_mismatch")
        let message = try #require(result.reply.message)
        #expect(message.contains("0.0.0-other"))
        #expect(message.contains(result.reply.version))
    }

    @Test("check tells what this Mac lacks")
    func check() async throws {
        let result = try await run("'\(try await simUseVersion())' check")
        // Both results are valid: the answer depends on the Mac that runs the tests.
        #expect(result.exitCode == (result.reply.ok ? 0 : 1))
        if !result.reply.ok {
            #expect(result.reply.code == "unsupported_host")
            #expect(result.reply.message?.isEmpty == false)
        }
    }

    @Test("wrong arguments are a usage error", arguments: ["", "1", "1 version extra"])
    func usage(arguments: String) async throws {
        let result = try await run(arguments)
        #expect(result.exitCode == 64)
        #expect(result.reply.code == "usage")
    }
}
