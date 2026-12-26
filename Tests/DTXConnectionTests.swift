// SPDX-License-Identifier: Apache-2.0
import Darwin
import Foundation
import os
import Testing
@testable import iOSDeviceBackend

@Suite("DTX service lifetime")
struct DTXConnectionTests {
    @Test("DTX stops using the socket before lockdown takes it back", .timeLimit(.minutes(1)))
    func borrowedSocket() async throws {
        var pair: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { for fd in pair { Darwin.close(fd) } }

        let connection = try DTXConnection(borrowing: pair[0])
        try connection.handshake()
        await connection.finish()
        #expect(fcntl(pair[0], F_GETFD) != -1)
        do {
            _ = try await connection.invoke("late", arguments: [], expectsReply: false)
            Issue.record("a write after teardown reached the socket")
        } catch DTXError.connectionClosed {
        }
    }

    /// `shutdown` can miss a reader that is just entering a blocking call.
    @Test("the reader ends when nothing wakes it", .timeLimit(.minutes(1)))
    func missedWake() async throws {
        var pair: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { Darwin.close(pair[0]) }

        let connection = try DTXConnection(borrowing: pair[0], wakeReader: { _ in })
        try connection.handshake()
        // A reader that stays in a blocking call ends here, so a regression
        // fails and does not hold up the test run.
        let peer = pair[1]
        let isOpen = OSAllocatedUnfairLock(initialState: true)
        @Sendable func closePeer() -> Bool {
            isOpen.withLock { isOpen in
                defer { isOpen = false }
                return isOpen && Darwin.close(peer) == 0
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { _ = closePeer() }
        await connection.finish()
        #expect(closePeer(), "only the end of the peer ended the reader")
    }

    @Test("large replies that arrive in pieces are complete", .timeLimit(.minutes(1)))
    func pieces() async throws {
        var pair: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { for fd in pair { Darwin.close(fd) } }

        let connection = try DTXConnection(borrowing: pair[0])
        let peer = pair[1]
        // A thread, because its calls block.
        Thread.detachNewThread {
            // The handshake comes first and gets no reply.
            let requests = (0..<3).compactMap { _ in Self.readRequest(from: peer) }.dropFirst()
            var stream = Data()
            // Not in the order of the requests, and without a gap between them.
            for request in requests.reversed() {
                guard let reply = try? Self.reply(to: request) else { return }
                stream.append(reply)
            }
            let sizes = [1, 30, 3, 7000, 100, 4096]
            var sent = 0, piece = 0
            while sent < stream.count {
                let next = stream.subdata(in: sent..<min(sent + sizes[piece % sizes.count], stream.count))
                let written = next.withUnsafeBytes { Darwin.write(peer, $0.baseAddress!, next.count) }
                guard written > 0 else { return }
                sent += written
                piece += 1
                // The reader finds no data for a while, also within a header.
                if piece < 8 { usleep(20_000) }
            }
        }
        try connection.handshake()
        async let first = connection.invoke("first", arguments: [], expectsReply: true)
        async let second = connection.invoke("second", arguments: [], expectsReply: true)
        let replies = try await [first, second].map { "\($0.propertyList)" }
        #expect(replies.map(\.count) == [Self.large("first").count, Self.large("second").count])
        #expect(replies == [Self.large("first"), Self.large("second")])
        await connection.finish()
    }

    private static func large(_ name: String) -> String {
        (0..<30_000).map { "\(name) \($0)" }.joined(separator: ",")
    }

    private static func readRequest(from fd: Int32) -> (identifier: UInt32, selector: String)? {
        func read(_ count: Int) -> Data? {
            var data = Data(count: count)
            let received = data.withUnsafeMutableBytes { recv(fd, $0.baseAddress!, count, MSG_WAITALL) }
            return received == count ? data : nil
        }
        guard let header = read(DTXFraming.headerSize).flatMap(DTXFraming.Header.init(decoding:)),
              let payload = read(Int(header.length)) else { return nil }
        return (header.identifier, payload.range(of: Data("second".utf8)) == nil ? "first" : "second")
    }

    private static func reply(to request: (identifier: UInt32, selector: String)) throws -> Data {
        let message = try DTXFraming.encodeRequest(
            selector: large(request.selector), arguments: [], identifier: request.identifier, expectsReply: false)
        var header = try #require(DTXFraming.Header(decoding: message))
        header.conversationIndex = 1
        return header.encoded + message.dropFirst(DTXFraming.headerSize)
    }
}
