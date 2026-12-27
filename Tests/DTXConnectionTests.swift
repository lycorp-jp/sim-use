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
        // Half a header: when it is gone, the reader is past its start and
        // waits for the rest, or is about to.
        let half = [UInt8](repeating: 0, count: DTXFraming.headerSize / 2)
        #expect(Darwin.write(peer, half, half.count) == half.count)
        var unread: Int32 = 1
        let deadline = ContinuousClock.now + .seconds(10)
        while ioctl(pair[0], Self.bytesToRead, &unread) == 0, unread > 0, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(unread == 0, "the reader did not start")
        try? await Task.sleep(for: .milliseconds(100))
        await connection.finish()
        #expect(closePeer(), "only the end of the peer ended the reader")
    }

    /// A reader waits as long as its session is open. On a thread of the
    /// cooperative pool, some sessions stop all other tasks of the process.
    @Test("many open connections leave the threads to the other tasks", .timeLimit(.minutes(1)))
    func readersLeavePool() async throws {
        var connections: [DTXConnection] = [], sockets: [Int32] = []
        defer { for socket in sockets { Darwin.close(socket) } }
        for _ in 0..<ProcessInfo.processInfo.activeProcessorCount * 2 {
            var pair: [Int32] = [-1, -1]
            try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
            sockets += pair
            try connections.append(DTXConnection(borrowing: pair[0]))
            try connections[connections.count - 1].handshake()
        }
        let expired = OSAllocatedUnfairLock(initialState: false)
        // A thread, because a dispatch queue also gets none when the pool is full.
        Thread.detachNewThread { [connections] in
            sleep(20)
            expired.withLock { $0 = true }
            for connection in connections { connection.close() }
        }
        try await Task.sleep(for: .milliseconds(100))
        await Task.detached(priority: .userInitiated) {}.value
        #expect(!expired.withLock { $0 }, "the task ran only after the connections closed")
        for connection in connections { await connection.finish() }
    }

    /// `FIONREAD`, a macro that Swift does not import.
    private static let bytesToRead: UInt = 0x4004_667F

    @Test("large replies that arrive in pieces are complete", .timeLimit(.minutes(1)))
    func pieces() async throws {
        var pair: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { Darwin.close(pair[0]) }
        let peer = pair[1]
        var enabled: Int32 = 1
        setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled)))
        // A thread, because its calls block. It owns `peer`, and its end also
        // ends the calls that got no reply.
        Thread.detachNewThread {
            defer { Darwin.close(peer) }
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
        let connection = try DTXConnection(borrowing: pair[0])
        // The time limit of the test does not end a call that waits for a reply.
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { connection.close() }
        let result: Result<[AXAuditValue], Error>
        do {
            try connection.handshake()
            async let first = connection.invoke("first", arguments: [], expectsReply: true)
            async let second = connection.invoke("second", arguments: [], expectsReply: true)
            result = .success(try await [first, second])
        } catch {
            result = .failure(error)
        }
        // Before the descriptor goes back.
        await connection.finish()
        let replies = try result.get().map { "\($0.propertyList)" }
        #expect(replies.map(\.count) == [Self.large("first").count, Self.large("second").count])
        #expect(replies == [Self.large("first"), Self.large("second")])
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
