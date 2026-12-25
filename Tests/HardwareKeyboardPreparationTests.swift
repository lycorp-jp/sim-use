// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

// Commands that send modified keys connect the hardware keyboard when
// the software keyboard is shown. That changes a setting of the device
// that stays, so it must not happen for a command that is refused, and
// not for batch steps whose standalone commands leave the keyboard alone.
// No simulator needed. Live coverage is in TypeTests and KeyComboTests.
@Suite("Hardware keyboard preparation")
@MainActor
struct HardwareKeyboardPreparationTests {
    private struct Refused: Error {}

    private func prepare(
        refused: Bool = false,
        shown: [Bool]
    ) async throws -> (connects: Int, pauses: Int) {
        var now = ContinuousClock.now
        var answers = shown
        var connects = 0
        var pauses = 0
        try await HIDInteractor.connectHardwareKeyboard(
            udid: "FAKE-UDID",
            logger: SimUseLogger(writeToStdErr: false),
            now: { now },
            checkDelivery: { if refused { throw Refused() } },
            softwareKeyboardShown: { answers.isEmpty ? true : answers.removeFirst() },
            connect: { connects += 1 },
            pause: { delay in
                pauses += 1
                now = now.advanced(by: delay)
            }
        )
        return (connects, pauses)
    }

    @Test("A refused key event throws before the keyboard setting is touched")
    func refusedDoesNotConnect() async {
        var connects = 0
        var reads = 0
        await #expect(throws: Refused.self) {
            try await HIDInteractor.connectHardwareKeyboard(
                udid: "FAKE-UDID",
                logger: SimUseLogger(writeToStdErr: false),
                checkDelivery: { throw Refused() },
                softwareKeyboardShown: { reads += 1; return true },
                connect: { connects += 1 },
                pause: { _ in }
            )
        }
        #expect(connects == 0)
        #expect(reads == 0)
    }

    @Test("No software keyboard, no switch")
    func hiddenDoesNotConnect() async throws {
        let result = try await prepare(shown: [false])
        #expect(result.connects == 0)
        #expect(result.pauses == 0)
    }

    @Test("Software keyboard shown: connects once and waits until it leaves")
    func shownConnectsAndWaits() async throws {
        let result = try await prepare(shown: [true, true, false])
        #expect(result.connects == 1)
        #expect(result.pauses == 2)
    }

    @Test("A keyboard that never leaves ends the wait without an error")
    func neverLeaves() async throws {
        let result = try await prepare(shown: [])
        #expect(result.connects == 1)
        #expect(result.pauses == 10)
    }

    @Test("A late wakeup cannot start another keyboard read")
    func lateWakeup() async throws {
        var now = ContinuousClock.now
        var reads = 0
        var pauses = 0
        try await HIDInteractor.connectHardwareKeyboard(
            udid: "FAKE-UDID",
            logger: SimUseLogger(writeToStdErr: false),
            now: { now },
            checkDelivery: {},
            softwareKeyboardShown: { reads += 1; return true },
            connect: {},
            pause: { _ in
                pauses += 1
                now = now.advanced(by: .seconds(4))
            }
        )
        #expect(reads == 1)
        #expect(pauses == 1)
    }

    @Test("A slow keyboard read counts toward the wait")
    func slowRead() async throws {
        var now = ContinuousClock.now
        var reads = 0
        var pauses = 0
        try await HIDInteractor.connectHardwareKeyboard(
            udid: "FAKE-UDID",
            logger: SimUseLogger(writeToStdErr: false),
            now: { now },
            checkDelivery: {},
            softwareKeyboardShown: {
                reads += 1
                now = now.advanced(by: .seconds(4))
                return true
            },
            connect: {},
            pause: { _ in pauses += 1 }
        )
        #expect(reads == 2)
        #expect(pauses == 1)
    }

    @Test("A failed keyboard read is not an error of the command")
    func readFailureIsBestEffort() async throws {
        var connects = 0
        try await HIDInteractor.connectHardwareKeyboard(
            udid: "FAKE-UDID",
            logger: SimUseLogger(writeToStdErr: false),
            checkDelivery: {},
            softwareKeyboardShown: { throw Refused() },
            connect: { connects += 1 },
            pause: { _ in }
        )
        #expect(connects == 0)
    }

    // MARK: - Batch steps

    private func parse(_ tokens: [String]) async throws -> [BatchPrimitive] {
        let context = BatchContext(
            simulatorUDID: "FAKE-UDID",
            axCachePolicy: .none,
            typeSubmissionMode: .chunked,
            typeChunkSize: 200,
            fetchElements: { _, _ in throw CLIError(errorDescription: "no simulator in unit tests") },
            calibrator: { _, _, _ in .identity() }
        )
        return try await BatchStepParser.parseStepTokens(
            tokens,
            globalUDID: "FAKE-UDID",
            context: context,
            logger: SimUseLogger(writeToStdErr: false)
        )
    }

    private func preparations(in primitives: [BatchPrimitive]) -> [Int] {
        primitives.enumerated().compactMap { index, primitive in
            if case .hostAction(let action) = primitive, action.label == BatchPrimitive.hardwareKeyboardLabel {
                return index
            }
            return nil
        }
    }

    @Test("`type` and `key-combo` steps prepare the keyboard first, once")
    func modifiedKeyStepsPrepare() async throws {
        #expect(preparations(in: try await parse(["type", "Hello World"])) == [0])
        #expect(preparations(in: try await parse(["key-combo", "--modifiers", "225", "--key", "4"])) == [0])
    }

    @Test("`key` and `key-sequence` steps leave the keyboard alone, as the standalone commands do")
    func rawKeyStepsDoNotPrepare() async throws {
        #expect(preparations(in: try await parse(["key", "42"])).isEmpty)
        #expect(preparations(in: try await parse(["key-sequence", "--keycodes", "11,8,15"])).isEmpty)
    }
}
