// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import CoreSimulator
import FBSimulatorControl
@testable import iOSSimBackend
import SimUseCore
import Testing

/// A request without an answer must end the read: a part of the screen looks
/// like all of it.
@Suite("Accessibility requests without an answer")
struct AccessibilityNoAnswerTests {
    /// Keeps the completion of each request, so that a test gives the answers.
    private final class Device: NSObject {
        private let lock = NSLock()
        private var completions: [(AXPTranslatorResponse) -> Void] = []
        /// Answers each request after the first `silent` ones.
        var silent = 0

        @objc(sendAccessibilityRequestAsync:completionQueue:completionHandler:)
        func send(_ request: AXPTranslatorRequest, queue: DispatchQueue, completion: @escaping (AXPTranslatorResponse) -> Void) {
            let number = lock.withLock { completions.append(completion); return completions.count }
            if number > silent { queue.async { completion(Self.response("answer \(number)")) } }
        }

        func answerLate(_ index: Int) { lock.withLock { completions[index] }(Self.response("late")) }

        private static func response(_ value: String) -> AXPTranslatorResponse {
            let response = AXPTranslatorResponse()
            response.resultData = value as NSString
            return response
        }

        func client() throws -> TranslatorClient {
            try FBSimulatorControlFrameworkLoader.accessibilityFrameworks.loadPrivateFrameworks(nil)
            return TranslatorClient(device: unsafeBitCast(self, to: SimDevice.self), timeout: 0.05)
        }
    }

    @Test("a late answer does not become the answer of the next request")
    func lateAnswer() throws {
        let device = Device()
        device.silent = 1
        let client = try device.client()
        #expect(throws: CLIError.self) { try client.guestAttribute(1, of: AXPTranslationObject()) }
        device.answerLate(0)
        try #expect(client.guestAttribute(2, of: AXPTranslationObject()) as? String == "answer 2")
        device.answerLate(0)
        try #expect(client.guestAttribute(3, of: AXPTranslationObject()) as? String == "answer 3")
    }

    @Test("a step that ignores the error does not hide it, and later requests do not wait")
    func readFails() async {
        var requests = 0
        func request() async throws {
            try await AccessibilityRead.requests(udid: "U") {
                requests += 1
                throw CLIError(errorDescription: "No answer.")
            }
        }
        await #expect(throws: AccessibilityNoAnswerError(udid: "U", detail: "No answer.")) {
            try await AccessibilityRead.run {
                try? await request()
                try? await request()
                return "a part of the screen"
            }
        }
        #expect(requests == 1)
    }

    @Test("a point without an element does not end the read, and a new read starts clean")
    func otherErrors() async throws {
        let result = try await AccessibilityRead.run {
            try? await AccessibilityRead.requests(udid: "U") { throw FBAccessibilityError.noTranslationObject }
            return try await AccessibilityRead.requests(udid: "U") { "screen" }
        }
        #expect(result == "screen")
    }

    @Test("a calibration waits one time and keeps its fallback")
    @MainActor
    func calibration() async {
        var requests = 0
        func request() async throws {
            try await AccessibilityRead.requests(udid: "U") {
                requests += 1
                throw CLIError(errorDescription: "No answer.")
            }
        }
        let result = await UISpaceCalibrationLoader.load(
            fallbackMessage: "native points",
            logger: SimUseLogger(),
            confirmSnapshot: { try? await request(); return nil },
            readTree: { try await request(); return .identity(advisory: nil) }
        )
        #expect(requests == 1)
        #expect(result.advisory?.kind == .orientationCalibrationFallback)
        #expect(result.advisory?.message == "native points")
    }

    @Test("a point without an element still lets a calibration read the tree")
    @MainActor
    func calibrationAfterMiss() async {
        let result = await UISpaceCalibrationLoader.load(
            fallbackMessage: "native points",
            logger: SimUseLogger(),
            confirmSnapshot: {
                try? await AccessibilityRead.requests(udid: "U") { throw FBAccessibilityError.noTranslationObject }
                return nil
            },
            readTree: { try await AccessibilityRead.requests(udid: "U") { .identity(advisory: nil) } }
        )
        #expect(result.advisory == nil)
    }

    @Test("a calibration inside a read does not hide that the read has no answer")
    func calibrationInsideRead() async {
        await #expect(throws: AccessibilityNoAnswerError.self) {
            try await AccessibilityRead.run {
                await AccessibilityRead.waitingOnce {
                    try? await AccessibilityRead.requests(udid: "U") { throw CLIError(errorDescription: "No answer.") }
                }
            }
        }
    }

    @Test("the error says what to do, and the daemon does not send the command again")
    func text() {
        let error = AccessibilityNoAnswerError(udid: "U", detail: "The service did not answer in 5 seconds.")
        #expect(error.localizedDescription == "The service did not answer in 5 seconds. The read of U stopped.")
        #expect(error.hint == "The app or the simulator can be busy. Run the command again one time.")
        #expect(DaemonErrorKind.classify(error) == .other)
    }
}
