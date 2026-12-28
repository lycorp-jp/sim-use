// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import FBSimulatorControl
import Foundation
import Testing
@testable import iOSSimBackend
@testable import SimUseCore

@Suite("Operation Stats Tests")
struct OperationStatsTests {
    private struct Command: SimUseExecutableCommand {
        static let configuration = CommandConfiguration(commandName: "fake-stats-cmd")
        @Flag(name: .customLong("json")) var jsonOutput = false

        func execute() async throws -> [String: Int] {
            OperationStats.count { $0.treeReads += 1 }
            try await HostWait.pause(for: .milliseconds(2))
            return [:]
        }

        func format(_ result: [String: Int]) -> CommandOutput { CommandOutput() }
    }

    @MainActor
    @Test("the request turns the counts on, so one daemon answers both clients")
    func daemonRequest() async throws {
        let snapshot = DaemonDispatch.Snapshot(pid: 1, startTime: Date(), udid: "U", simUseVersion: "v")
        func answer(stats: Bool) async throws -> DaemonClientSuccessPayload<[String: Int]> {
            let wire = try JSONEncoder().encode(DaemonRequest(cmd: "fake-stats-cmd", stats: stats))
            let request = try JSONDecoder().decode(DaemonRequest.self, from: wire)
            var response = Data()
            try await withExclusiveCommandParser({ _ in try Command.parse([]) }) {
                response = await DaemonDispatch.handle(request, snapshot: snapshot).responseData
            }
            return try JSONDecoder().decode(DaemonClientSuccessPayload<[String: Int]>.self, from: response)
        }
        #expect(try await answer(stats: false).stats == nil)
        for _ in 0..<2 {
            let report = try #require(try await answer(stats: true).stats)
            #expect(report.action.treeReads == 1)
            #expect(report.action.waitMs == 2)
            #expect(report.settle == nil)
        }
        #expect(try await answer(stats: false).stats == nil)
    }

    @Test("a command that runs without a daemon has the same counts")
    func inProcess() async throws {
        let command = try Command.parse([])
        #expect(try await command.resolveExecutionResult(countOperations: false).stats == nil)
        let report = try #require(try await command.resolveExecutionResult(countOperations: true).stats)
        #expect(report.action.treeReads == 1)
        #expect(report.action.waitMs == 2)
        #expect(report.settle == nil)
    }

    @Test("an older client sends no stats field, and a request without it is the same as before")
    func wire() throws {
        let old = try JSONDecoder().decode(DaemonRequest.self, from: Data(#"{"cmd":"ui","args":[]}"#.utf8))
        #expect(!old.stats)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(old), as: UTF8.self) == #"{"args":[],"cmd":"ui"}"#)
        #expect(OperationStats.isRequested(["SIM_USE_STATS": "1"]))
        #expect(!OperationStats.isRequested([:]))
    }

    @Test("the envelope has the counts only when there are any")
    func envelope() throws {
        let plain = String(decoding: try JSONEnvelopeWriter.encodeSuccess([1]), as: UTF8.self)
        #expect(plain == #"{"data":[1],"ok":true}"#)
        let counted = String(decoding: try JSONEnvelopeWriter.encodeSuccess([1], stats: .init()), as: UTF8.self)
        #expect(counted.contains(#""stats":{"action":{"#))
    }

    @Test("commands that run at the same time do not share counts")
    func parallel() async {
        await withTaskGroup(of: Bool.self) { group in
            for n in 1...8 {
                group.addTask {
                    let stats = OperationStats()
                    await OperationStats.$current.withValue(stats) {
                        for _ in 0..<n {
                            OperationStats.count { $0.pointReads += 1 }
                            await Task.yield()
                        }
                        await withTaskGroup(of: Void.self) { children in
                            for _ in 0..<n { children.addTask { OperationStats.count { $0.treeReads += 1 } } }
                        }
                    }
                    return stats.report.action.pointReads == n && stats.report.action.treeReads == n
                }
            }
            for await right in group { #expect(right) }
        }
        OperationStats.count { $0.treeReads += 1 }  // Nobody counts: no effect and no crash.
    }

    @MainActor
    @Test("the keys of a composite count one by one, and it is one delivery")
    func events() {
        let stats = OperationStats()
        OperationStats.$current.withValue(stats) {
            SimulatorHIDEvent.composite([.shortKeyPress(4), .delay(0.05), .shortKeyPress(5)]).countOperations()
        }
        #expect(stats.report.action.inputEvents == 4)
        #expect(stats.report.action.inputSends == 1)
        #expect(stats.report.action.waitMs == 50)
    }

    @Test("the wait for the screen is a part of its own and says why it ended")
    func settle() async {
        struct Failure: Error {}
        func report(moving: Bool = false, fails: Bool = false) async -> OperationStats.Report {
            let stats = OperationStats()
            await OperationStats.$current.withValue(stats) {
                OperationStats.count { $0.inputEvents += 2 }
                var clock = 0.0, reads = 0
                _ = await ActionSettle.observe(
                    baseline: nil, settings: .init(quiet: 0.5), now: { clock }, sleep: { clock += max($0, 0.01) },
                    fetch: { _ in
                        reads += 1
                        OperationStats.count { $0.treeReads += 1 }
                        if fails { throw Failure() }
                        let entry = Outline.Entry(
                            aliases: Outline.Aliases(at: 1), role: "Button", label: moving ? "\(reads)" : "A",
                            frame: Outline.Frame(x: 0, y: 0, width: 100, height: 40),
                            region: Outline.Region(kind: "content"), states: []
                        )
                        return WaitSnapshot(appLabel: "App", entries: [entry])
                    }
                )
            }
            return stats.report
        }
        let still = await report()
        #expect(still.settleEnd == .settled)
        #expect(still.action.inputEvents == 2)
        #expect(still.action.treeReads == 0)
        #expect((still.settle?.treeReads ?? 0) > 0)
        #expect(await report(moving: true).settleEnd == .limit)
        #expect(await report(fails: true).settleEnd == .failed)
    }

    /// Without this, a new pause would be missing from the counts and nobody
    /// would see it.
    @Test("a command pauses with HostWait")
    func pausesAreCounted() throws {
        /// Files that pause outside of the work of a measured command.
        let allowed: [String: String] = [
            "SimUseCore/OperationStats.swift": "HostWait itself",
            "SimUseCore/Daemon/DaemonClient.swift": "the client waits for the daemon",
            "SimUseCore/Daemon/DaemonCommand.swift": "stops a daemon",
            "SimUseCore/ProcessControl.swift": "the frame rate of a video",
            "SimUseVideo/VideoCommandSupport.swift": "video",
            "SimUse/Commands/SpikeDaemon.swift": "an experiment",
            "SimUse/Commands/DeviceText.swift": "a deadline next to the work, not a pause of it",
            "SimUse/Commands/Viewer.swift": "runs until it is stopped",
            "iOSSimBackend/HID/HIDSendDeadline.swift": "a deadline next to the work, not a pause of it",
            "iOSSimBackend/Sim/BundleIdentifierResolver.swift": "waits for a child process to exit",
            "iOSDeviceBackend/AXAudit/AXAuditClient.swift": "physical devices have no counts",
            "iOSDeviceBackend/Frames/TranslatorSession.swift": "a deadline next to the work, not a pause of it",
            "iOSDeviceBackend/Input/IOSDeviceInput.swift": "a deadline next to the work, not a pause of it",
            "DeviceInput/InputSender.swift": "a separate program, for physical devices",
        ]
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let pause = try Regex(#"\b(Task|Thread|[cC]lock)\.sleep\(|\bu?sleep\(\d|\bnanosleep\("#)
        var found: Set<String> = []
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            if code.contains(where: { $0.contains(pause) }) {
                found.insert(String(file.path.dropFirst(sources.path.count + 1)))
            }
        }
        #expect(found == Set(allowed.keys))
    }
}
