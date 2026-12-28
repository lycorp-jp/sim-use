// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import Foundation
import IOSAccessibility
import os

/// One session with the accessibility service of a physical device that gives
/// the position of each element, of any app. The answers come in the order of
/// the requests, and do not name the element.
/// Work record: docs/ai/070-device-ui-with-frames/000-plan.md
final class TranslatorSession {
    static let serviceName = "com.apple.accessibility.axAuditDaemon.remoteAXService"

    private let connection: DTXConnection
    private let descriptor: Int32
    private var events: AsyncThrowingStream<Data, Error>.Iterator
    /// Ends when the connection closes.
    private let closed: AsyncStream<Never>
    private let answerTime: Duration
    /// No answer after this time is used.
    private let end: ContinuousClock.Instant?
    private let closeTime: Duration
    private let deadline: OSAllocatedUnfairLock<ContinuousClock.Instant>
    private let watchdog: Task<Void, Error>

    /// Takes over `descriptor`. `finish` must follow.
    init(
        descriptor: Int32, until end: ContinuousClock.Instant? = nil,
        answerTime: Duration = .seconds(10), closeTime: Duration = .seconds(2)
    ) throws {
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let (closed, closing) = AsyncStream<Never>.makeStream()
        let connection = try DTXConnection(borrowing: descriptor, onEvent: { event in
            switch event {
            case .success(let event):
                if event.selector == "processDataFromRemoteDevice:", let archive = event.arguments.first { continuation.yield(archive) }
            case .failure(let error):
                continuation.finish(throwing: error)
                closing.finish()
            }
        })
        let deadline = OSAllocatedUnfairLock(initialState: Self.limit(answerTime, end))
        (self.descriptor, self.connection, self.deadline, self.closed) = (descriptor, connection, deadline, closed)
        (self.answerTime, self.closeTime, self.end) = (answerTime, closeTime, end)
        events = stream.makeAsyncIterator()
        watchdog = Task {
            while true {
                let next = deadline.withLock { $0 }
                // The connection stays open: `finish` still has to send the end.
                guard next > .now else {
                    return continuation.finish(throwing: next == end ? TranslatorSessionError.timeIsOver : .noAnswer)
                }
                try await Task.sleep(until: next)
            }
        }
    }

    private static func limit(_ answerTime: Duration, _ end: ContinuousClock.Instant?) -> ContinuousClock.Instant {
        let next = ContinuousClock.now + answerTime
        return end.map { min($0, next) } ?? next
    }

    func start() throws {
        // Without compression, which this client cannot read.
        try connection.handshake(capabilities: ["com.apple.private.DTXConnection": 1])
        try connection.post("clientNeedsAccessibility:", arguments: [.bool(true)])
    }

    /// The device gets so much time for the end of a session, also after `end`.
    static let shortestCloseTime = Duration.milliseconds(300)

    /// Without this end, the device goes on with its own dump of the tree, and
    /// does not answer the next session for more than 10 seconds.
    func finish() async {
        watchdog.cancel()
        let closeTime = end.map { min(self.closeTime, max($0 - .now, Self.shortestCloseTime)) } ?? self.closeTime
        if (try? connection.post("clientNeedsAccessibility:", arguments: [.bool(false)])) != nil {
            // The device closes the connection when it is done.
            let limit = Task { [connection] in
                try await Task.sleep(for: closeTime)
                connection.close()
            }
            for await _ in closed {}
            limit.cancel()
        }
        await connection.finish()
        close(descriptor)
    }

    func frontmostApplication() async throws -> AXPTranslationObject? {
        try send(.frontmostApplication, to: nil, ["displayId": NSNumber(value: 0)])
        return try await answer(.frontmostApplication) as? AXPTranslationObject
    }

    /// `point` is in the axes of the screen in portrait.
    func hitTest(_ point: CGPoint) async throws -> AXPTranslationObject? {
        try send(.hitTest, to: nil, ["point": NSValue(point: point), "displayId": NSNumber(value: 0)])
        return try await answer(.hitTest) as? AXPTranslationObject
    }

    func requestValues(_ attributes: [ElementAttribute], of element: AXPTranslationObject) throws {
        try send(.multipleAttributes, to: element, ["attributes": attributes.map { NSNumber(value: $0.rawValue) }])
    }

    /// The answer to the oldest open `requestValues`; nil when the element is gone.
    func nextValues() async throws -> ElementValues.Values? {
        guard let answer = try await answer(.multipleAttributes) else { return nil }
        guard let result = answer as? [NSNumber: Any] else { throw TranslatorSessionError.unknownAnswer }
        return Dictionary(uniqueKeysWithValues: result.compactMap { number, value in
            ElementAttribute(rawValue: number.uint64Value).map { ($0, value) }
        })
    }

    /// Reads an attribute by its number on the device, such as 2095.
    func guestAttribute(_ number: Int, of element: AXPTranslationObject) async throws -> Any? {
        try send(.attribute, to: element, attributeType: TranslatorArchive.guestAttributeType, ["parameter": NSNumber(value: number)])
        return try await answer(.attribute)
    }

    private func send(
        _ type: TranslatorArchive.RequestType, to element: AXPTranslationObject?, attributeType: UInt64 = 0, _ parameters: [String: Any]
    ) throws {
        let request = try TranslatorArchive.request(type, to: element, attributeType: attributeType, parameters)
        try connection.post("processDataFromHost:", arguments: [.data(request)])
    }

    private func answer(_ type: TranslatorArchive.RequestType) async throws -> Any? {
        deadline.withLock { $0 = Self.limit(answerTime, end) }
        while let archive = try await events.next() {
            guard let answer = try TranslatorArchive.answer(archive) else { continue }
            guard answer.type == type else { throw TranslatorSessionError.wrongAnswer }
            return answer.result
        }
        throw DTXError.connectionClosed
    }
}

enum TranslatorSessionError: Error, LocalizedError {
    case noAnswer
    case timeIsOver
    case wrongAnswer
    case unknownAnswer

    var errorDescription: String? {
        switch self {
        case .noAnswer: "the accessibility service of the device did not answer"
        case .timeIsOver: "the time for the read is over"
        case .wrongAnswer: "the accessibility service of the device gave an answer to a different request"
        case .unknownAnswer: "the accessibility service of the device gave an answer with an unknown format"
        }
    }
}
