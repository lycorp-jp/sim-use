// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// One read of the screen, which fails when a request gets no answer.
///
/// A read has many steps that go on after an error, because a point without an
/// element is an error too. Such a step would hide that the service did not
/// answer: the result would miss elements, and each later request would wait
/// again. So the read keeps the first request without an answer. Its later
/// requests fail at once, and at the end the read fails.
final class AccessibilityRead: @unchecked Sendable {
    @TaskLocal private static var current: AccessibilityRead?

    private let lock = NSLock()
    private var failure: AccessibilityNoAnswerError?

    static func run<T>(_ body: () async throws -> T) async throws -> T {
        let read = AccessibilityRead()
        do {
            let result = try await $current.withValue(read) { try await body() }
            try read.check()
            return result
        } catch {
            try read.check()
            throw error
        }
    }

    /// Runs steps that have an answer of their own when the service does not
    /// answer, such as the calibration of an action. They do not fail, but
    /// they wait for a request without an answer only one time.
    static func waitingOnce<T>(
        isolation: isolated (any Actor)? = #isolation, _ body: () async -> T
    ) async -> T {
        // Inside a read, the read must see the failure.
        guard current == nil else { return await body() }
        return await $current.withValue(AccessibilityRead()) { await body() }
    }

    /// Runs requests of `TranslatorClient`, which throws a `CLIError` only
    /// when there is no answer.
    static func requests<T>(udid: String, _ body: () async throws -> T) async throws -> T {
        let read = current
        try read?.check()
        do {
            return try await body()
        } catch let error as CLIError {
            let failure = AccessibilityNoAnswerError(udid: udid, detail: error.localizedDescription)
            read?.lock.withLock { read?.failure = failure }
            throw failure
        }
    }

    private func check() throws {
        if let failure = lock.withLock({ failure }) { throw failure }
    }
}

/// The accessibility service did not answer, so there is no result: a part of
/// the screen would look like all of it.
public struct AccessibilityNoAnswerError: LocalizedError, HintProviding, Equatable {
    public let udid: String
    let detail: String

    public var errorDescription: String? { "\(detail) The read of \(udid) stopped." }

    public var hint: String? { "The app or the simulator can be busy. Run the command again one time." }
}
