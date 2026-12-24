// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import FBSimulatorControl
import Foundation
import SimUseCore
import Testing

/// A tap by name after an earlier step waits until its target stays at one place.
@Suite("Batch — a target must rest before the tap")
@MainActor
struct BatchTargetRestTests {
    /// Reads with a fake clock: each entry is what one read finds, nil for no target.
    private final class Screen {
        var time: TimeInterval = 0
        var reads: [Double?]
        var readDuration: TimeInterval = 0.2
        /// How late each sleep ends; none when empty.
        var sleepDelays: [TimeInterval] = []
        private(set) var readTimes: [TimeInterval] = []

        init(_ reads: [Double?]) { self.reads = reads }

        func wait(from first: Double, limit: TimeInterval = 3) async throws -> Double {
            try await TargetRest.wait(
                for: first, quiet: 0.5, limit: limit,
                place: { (x: $0, y: 100) },
                now: { self.time },
                sleep: { self.time += $0 + (self.sleepDelays.isEmpty ? 0 : self.sleepDelays.removeFirst()) },
                read: {
                    self.time += self.readDuration
                    self.readTimes.append(self.time)
                    let found = self.reads.count > 1 ? self.reads.removeFirst() : self.reads[0]
                    guard let found else { throw ElementResolutionError.notFound(kind: "label", value: "Target", candidates: [], candidateKind: "labels", suggestedAlternative: nil) }
                    return found
                }
            )
        }
    }

    @Test("a target that is still needs one more read")
    func still() async throws {
        let screen = Screen([50])
        #expect(try await screen.wait(from: 50) == 50)
        #expect(screen.readTimes == [0.7])
    }

    @Test("a target that moved is tapped where it stopped")
    func stops() async throws {
        let screen = Screen([20, 5, 5.4])
        #expect(try await screen.wait(from: 53) == 5.4)
        #expect(screen.readTimes.count == 3)
    }

    @Test("a target that was gone in between has to rest again")
    func gone() async throws {
        let screen = Screen([nil, 50, 50])
        #expect(try await screen.wait(from: 50) == 50)
        #expect(screen.readTimes.count == 3)
    }

    @Test("a target that never stops fails, and the message says what to do")
    func neverStops() async throws {
        let screen = Screen((1...40).map { Double($0 * 10) })
        let error = await #expect(throws: TargetRest.NotAtRest.self) { try await screen.wait(from: 0) }
        let text = try #require(error?.errorDescription)
        #expect(text.contains("kept moving for 3 s"))
        #expect(text.contains("--wait-timeout"))
        #expect(text.contains("separate commands"))
    }

    @Test("no read starts after the limit")
    func stopsTooLate() async throws {
        let screen = Screen([10, 20, 30, 40, 40])
        await #expect(throws: TargetRest.NotAtRest.self) { try await screen.wait(from: 0) }
        #expect(screen.readTimes.count == 4)
    }

    @Test("no read starts when the sleep before it ends after the limit")
    func sleepEndsLate() async throws {
        let screen = Screen([10, 20, 20])
        screen.readDuration = 0.75
        screen.sleepDelays = [0, 0, 0.01]
        await #expect(throws: TargetRest.NotAtRest.self) { try await screen.wait(from: 0) }
        #expect(screen.readTimes.count == 2)
    }

    @Test("a slow read that ends after the limit still finds the target at rest")
    func slowRead() async throws {
        let screen = Screen([50])
        screen.readDuration = 4
        #expect(try await screen.wait(from: 50) == 50)
        #expect(screen.readTimes == [4.5])
    }

    @Test("a target that went away and did not come back is not found")
    func staysAway() async throws {
        let screen = Screen([nil])
        await #expect(throws: ElementResolutionError.self) { try await screen.wait(from: 50) }
    }

    // MARK: - Which steps wait

    private func reads(
        policy: AXCachePolicy, firstReadBeforeInput: Bool = false, sent: [BatchPrimitive]
    ) async throws -> Int {
        var count = 0
        let tree = try JSONDecoder().decode([AccessibilityElement].self, from: Data(#"""
        [{"type": "Button", "frame": {"x": 0, "y": 0, "width": 100, "height": 40}, "AXLabel": "Target", "enabled": true}]
        """#.utf8))
        let context = BatchContext(
            simulatorUDID: "FAKE-UDID", axCachePolicy: policy, typeSubmissionMode: .chunked, typeChunkSize: 200,
            // The clock is real here, and a sleep on a busy CI machine can end seconds late.
            quiet: 0.01, restLimit: 60,
            fetchElements: { _, _ in count += 1; return tree },
            calibrator: { _, _, _ in .identity() }
        )
        func tap() async throws {
            context.beginStep()
            _ = try await BatchStepParser.parseStepTokens(
                ["tap", "--label", "Target"], globalUDID: "FAKE-UDID", context: context,
                logger: SimUseLogger(writeToStdErr: false)
            )
        }
        if firstReadBeforeInput { try await tap() }
        let before = count
        context.willRun(sent)
        try await tap()
        return count - before
    }

    private var touch: [BatchPrimitive] { [.hidMergeable(.tapAt(x: 1, y: 1))] }

    @Test("a tap that reads after input waits, also without --wait-timeout", arguments: AXCachePolicy.allCases)
    func readsAfterInput(policy: AXCachePolicy) async throws {
        #expect(try await reads(policy: policy, sent: touch) == 2)
    }

    @Test("a tap without input before it does not wait")
    func noInput() async throws {
        #expect(try await reads(policy: .none, sent: []) == 1)
        #expect(try await reads(policy: .none, sent: [.hostSleep(0)]) == 1)
    }

    @Test("a target of the reused snapshot does not wait")
    func cached() async throws {
        #expect(try await reads(policy: .perBatch, firstReadBeforeInput: true, sent: touch) == 0)
    }

    @Test("a step after a failed one does not tap from its snapshot", arguments: ["Target", "Missing"])
    func failedStepLeavesNoSnapshot(firstLabel: String) async throws {
        var count = 0
        let context = BatchContext(
            simulatorUDID: "FAKE-UDID", axCachePolicy: .perBatch, typeSubmissionMode: .chunked, typeChunkSize: 200,
            quiet: 0.01, restLimit: 0.05,
            fetchElements: { _, _ in
                count += 1
                return try JSONDecoder().decode([AccessibilityElement].self, from: Data(#"""
                [{"type": "Button", "frame": {"x": \#(count * 10), "y": 0, "width": 100, "height": 40}, "AXLabel": "Target", "enabled": true}]
                """#.utf8))
            },
            calibrator: { _, _, _ in .identity() }
        )
        func tap(_ label: String) async throws {
            context.beginStep()
            _ = try await BatchStepParser.parseStepTokens(
                ["tap", "--label", label], globalUDID: "FAKE-UDID", context: context,
                logger: SimUseLogger(writeToStdErr: false)
            )
        }
        context.willRun(touch)
        await #expect(throws: (any Error).self) { try await tap(firstLabel) }
        let before = count
        await #expect(throws: TargetRest.NotAtRest.self) { try await tap("Target") }
        #expect(count > before)
    }
}
