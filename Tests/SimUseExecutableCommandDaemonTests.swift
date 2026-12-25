// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
@testable import iOSSimBackend
import ArgumentParser
import Foundation
import Testing
@testable import SimUseCore

// MARK: - Fixtures

/// Minimal `SimUseExecutableCommand` whose `resolveDeferredArguments`
/// flips a flag we can read back inside `execute()`. If the daemon-side
/// dispatcher forgets to call resolveDeferredArguments before execute,
/// `executedSawResolved` will report false and the test fails.
private struct FakeDaemonCommand: SimUseExecutableCommand {
    static let configuration = CommandConfiguration(commandName: "fake-daemon-cmd")

    @Flag(name: .customLong("json"))
    var jsonOutput: Bool = false

    /// Toggled by resolveDeferredArguments(); read by execute().
    var resolveCalled: Bool = false

    /// Lets a test simulate the resolver throwing (e.g. "no booted
    /// simulator") so we can verify `executeAsDaemonResponse`
    /// propagates the failure instead of running execute() blindly.
    var resolveShouldThrow: Bool = false

    var simulatorUDIDForDaemon: String? { "FAKE-UDID" }

    mutating func resolveDeferredArguments() throws {
        if resolveShouldThrow {
            throw ResolverProbe.simulated
        }
        resolveCalled = true
    }

    func execute() async throws -> FakeResult {
        FakeResult(resolveWasCalledBeforeExecute: resolveCalled)
    }

    func format(_ result: FakeResult) -> CommandOutput { CommandOutput() }

    struct FakeResult: Codable, Equatable {
        let resolveWasCalledBeforeExecute: Bool
    }
}

private struct FakeAdvisoryCommand: SimUseExecutableCommand {
    static let configuration = CommandConfiguration(commandName: "fake-advisory-cmd")

    @Flag(name: .customLong("json"))
    var jsonOutput: Bool = false

    func execute() async throws -> FakeResult {
        FakeResult()
    }

    func format(_ result: FakeResult) -> CommandOutput { CommandOutput() }

    struct FakeResult: Codable, CommandAdvisoryProviding {
        var commandAdvisory: CommandAdvisory? {
            CommandAdvisory(kind: .fullScreenTapTarget, message: "check target")
        }
    }
}

private enum ResolverProbe: LocalizedError {
    case simulated
    var errorDescription: String? { "simulated resolver failure" }
}

// MARK: - Tests

@Suite("SimUseExecutableCommand.executeAsDaemonResponse")
struct DaemonExecuteOrderTests {
    @Test("calls resolveDeferredArguments before execute() so daemon-side parses see resolved state")
    func resolveRunsBeforeExecute() async throws {
        var cmd = FakeDaemonCommand()
        let data = try await cmd.executeAsDaemonResponse(id: nil)

        struct Envelope: Decodable {
            let data: FakeDaemonCommand.FakeResult
        }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        #expect(envelope.data.resolveWasCalledBeforeExecute)
    }

    @Test("propagates resolveDeferredArguments failure without invoking execute()")
    func resolveFailureSkipsExecute() async throws {
        var cmd = FakeDaemonCommand()
        cmd.resolveShouldThrow = true

        do {
            _ = try await cmd.executeAsDaemonResponse(id: nil)
            Issue.record("expected the resolver error to propagate")
        } catch let error as ResolverProbe {
            #expect(error == .simulated)
        }
    }

    @Test("daemon response carries command advisory outside data")
    func commandAdvisoryIsTopLevel() async throws {
        var cmd = FakeAdvisoryCommand()
        let data = try await cmd.executeAsDaemonResponse(id: nil)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text == #"{"advisory":{"kind":"full_screen_tap_target","message":"check target"},"data":{},"ok":true}"#)
    }
}

private struct ReadApp: SimUseExecutableCommand {
    var jsonOutput: Bool = false
    var package = "com.example.B"

    func execute() async throws -> DescribeUIResult {
        DescribeUIResult(platform: .android, raw: nil, outline: "", entries: [], lists: [],
                         screen: .init(x: 0, y: 0, width: 400, height: 800), appLabel: "", appPackage: package)
    }

    func format(_ result: DescribeUIResult) -> CommandOutput { CommandOutput() }

    mutating func response(_ advisory: ProcessAdvisory) async throws -> ProcessAdvisory? {
        struct Response: Decodable { let process: ProcessAdvisory? }
        let data = try await executeAsDaemonResponse(id: nil, processAdvisory: advisory)
        return try JSONDecoder().decode(Response.self, from: data).process
    }
}

@Suite("Process reminders in daemon responses")
struct ProcessAdvisoryScopeTests {
    @Test("An exit while B is in front is reported once, without losing the pending deaths")
    func exitInAnotherApp() async throws {
        let a = ProcessEvent(kind: .disappeared, bundleId: "com.example.A", pid: 11, confidence: .high)
        let c = ProcessEvent(kind: .disappeared, bundleId: "com.example.C", pid: 13, confidence: .high)
        let first = ProcessAdvisory(events: [a], pending: [a])
        let later = ProcessAdvisory(events: [], pending: [a, c])
        var command = ReadApp()
        let report = try await command.response(first)
        #expect(report == first)
        #expect(report.flatMap(ProcessAdvisoryRenderer.banner)?.contains("PROCESS DISAPPEARED") == true)
        let other = try await command.response(later)
        #expect(other == nil)
        command.package = ""
        let unknown = try await command.response(later)
        #expect(unknown == nil)
        command.package = a.bundleId
        let matching = try await command.response(later)
        #expect(matching?.pending == [a])
        command.package = "com.example.B"
        command.jsonOutput = true
        let json = try await command.response(later)
        #expect(json == later)
    }

    @Test("A launcher keeps all reminders; only a text read with a foreground app needs the lookup")
    func launcher() async throws {
        let app = ProcessEvent(kind: .disappeared, bundleId: "com.example.A", pid: 11, confidence: .high)
        let pending = ProcessAdvisory(events: [], pending: [app])
        var command = ReadApp()
        command.package = "org.example.home"
        let data = try await command.executeAsDaemonResponse(id: nil, processAdvisory: pending, homePackage: { "org.example.home" })
        #expect(String(decoding: data, as: UTF8.self).contains("com.example.A"))
        let unexpected: @Sendable () -> String? = { Issue.record("Unexpected HOME lookup"); return nil }
        _ = try await command.executeAsDaemonResponse(id: nil, homePackage: unexpected)
        let first = ProcessAdvisory(events: [app], pending: [app])
        _ = try await command.executeAsDaemonResponse(id: nil, processAdvisory: first, homePackage: unexpected)
        command.jsonOutput = true
        _ = try await command.executeAsDaemonResponse(id: nil, processAdvisory: pending, homePackage: unexpected)
        command.jsonOutput = false
        command.package = ""
        _ = try await command.executeAsDaemonResponse(id: nil, processAdvisory: pending, homePackage: unexpected)
    }
}
