// SPDX-License-Identifier: Apache-2.0
import Darwin
import FBControlCore
import FBDeviceControl
import Foundation
import os

/// A DTX control channel over one lockdown service connection.
///
/// Requests are pipelined: each carries its own message identifier and a
/// reader task hands replies back to whoever is waiting on that identifier. A
/// tree walk can therefore have many hierarchy reads in flight, which is most
/// of the difference between a snappy `ui` and a sluggish one.
///
/// This is only safe because the transport talks to the raw socket. Reading and
/// writing `LockdownServiceConnection` itself from two threads fails the socket
/// with `Protocol not supported`; a plain fd is full duplex.
///
/// The daemon also pushes unsolicited events (focus changes, app state) down
/// the same channel. Each peer allocates identifiers independently, so an event
/// can collide with a pending request identifier; `conversationIndex` separates
/// new messages from replies. Events go to `onEvent`, or are dropped without it.
public final class DTXConnection: DTXInvoking, Sendable {
    /// Gets each event in order, and the reason when the connection closes.
    typealias EventHandler = @Sendable (Result<DTXFraming.Event, Error>) -> Void

    private struct State {
        var pending: [UInt32: CheckedContinuation<DTXFraming.Reply, Error>] = [:]
        var nextIdentifier: UInt32 = 1
        var isClosed = false
        var reader: Task<Void, Never>?
    }

    private let socket: Int32
    private let wakeReader: @Sendable (Int32) -> Void
    private let onEvent: EventHandler?
    private let state = OSAllocatedUnfairLock(initialState: State())
    /// Held across the blocking write so two senders cannot interleave frames.
    private let writeGate = OSAllocatedUnfairLock(initialState: ())

    /// Talks to the raw socket rather than `LockdownServiceConnection`'s own
    /// send/receive. Those push bytes through the connection's SSL context,
    /// but this daemon wants the DTX stream in plaintext once lockdown has
    /// finished starting the service — encrypted frames make the device hang
    /// up on the first message.
    public convenience init(connection: LockdownServiceConnection) throws {
        guard let reference = connection.connection else {
            throw DTXError.connectionClosed
        }
        try self.init(borrowing: connection.calls.ServiceConnectionGetSocket(reference))
    }

    /// `wakeReader` is for tests of a reader that it does not wake.
    init(
        borrowing socket: Int32,
        wakeReader: @escaping @Sendable (Int32) -> Void = { _ = shutdown($0, SHUT_RDWR) },
        onEvent: EventHandler? = nil
    ) throws {
        guard socket >= 0 else { throw DTXError.connectionClosed }
        // A shutdown racing a write must fail that write, not kill the CLI.
        var enabled: Int32 = 1
        guard setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 else {
            throw DTXError.connectionClosed
        }
        self.socket = socket
        self.wakeReader = wakeReader
        self.onEvent = onEvent
    }

    /// The service owns the descriptor. Wake the reader, then join it before
    /// the service can recycle the descriptor number.
    func finish() async {
        let reader = state.withLock { $0.reader }
        close()
        await reader?.value
        state.withLock { $0.reader = nil }
    }

    /// Announces host capabilities. The daemon answers with its channel list,
    /// which this client does not need — everything it calls lives on the
    /// control channel.
    public func handshake() throws {
        try handshake(capabilities: ["com.apple.private.DTXBlockCompression": 2, "com.apple.private.DTXConnection": 1])
    }

    func handshake(capabilities: [String: Int]) throws {
        try write(try DTXFraming.encodeRequest(
            selector: "_notifyOfPublishedCapabilities:",
            arguments: [capabilities],
            identifier: claimIdentifier(),
            expectsReply: false
        ))
        startReading()
    }

    public func invoke(
        _ selector: String,
        arguments: [AXAuditValue],
        expectsReply: Bool
    ) async throws -> AXAuditValue {
        let identifier = claimIdentifier()
        let request = try DTXFraming.encodeRequest(
            selector: selector,
            arguments: arguments.map(\.propertyList),
            identifier: identifier,
            expectsReply: expectsReply
        )

        guard expectsReply else {
            try write(request)
            return .null
        }

        let reply: DTXFraming.Reply = try await withCheckedThrowingContinuation { continuation in
            let accepted = state.withLock { state -> Bool in
                guard !state.isClosed else { return false }
                state.pending[identifier] = continuation
                return true
            }
            guard accepted else {
                continuation.resume(throwing: DTXError.connectionClosed)
                return
            }
            do {
                try write(request)
            } catch {
                resume(identifier: identifier, with: .failure(error))
            }
        }
        guard let returnValue = reply.returnValue else { return .null }
        return AXAuditValue(propertyList: returnValue)
    }

    /// Sends a call without waiting. The device still replies: some services
    /// take only calls that expect a reply. An error in the reply closes the connection.
    func post(_ selector: String, arguments: [AXAuditValue]) throws {
        try write(try DTXFraming.encodeRequest(
            selector: selector, arguments: arguments.map(\.propertyList), identifier: claimIdentifier(), expectsReply: true))
    }

    public func close(because error: Error? = nil) {
        let waiting = state.withLock { state -> [CheckedContinuation<DTXFraming.Reply, Error>] in
            guard !state.isClosed else { return [] }
            state.isClosed = true
            wakeReader(socket)
            defer { state.pending.removeAll() }
            return Array(state.pending.values)
        }
        // A writer that passed the check below must finish within the scope.
        writeGate.withLock { _ in }
        let reason = error ?? DTXError.connectionClosed
        waiting.forEach { $0.resume(throwing: reason) }
        onEvent?(.failure(reason))
    }

    // MARK: - Socket

    private func claimIdentifier() -> UInt32 {
        state.withLock { state in
            state.nextIdentifier += 1
            return state.nextIdentifier
        }
    }

    private func write(_ data: Data) throws {
        try writeGate.withLock { _ in
            guard !state.withLock({ $0.isClosed }) else { throw DTXError.connectionClosed }
            try data.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let written = Darwin.write(socket, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                    guard written > 0 else { throw DTXError.connectionClosed }
                    offset += written
                }
            }
        }
    }

    /// How long the reader waits before it looks again whether the connection
    /// is closed, in milliseconds.
    ///
    /// On macOS, `shutdown` of a Unix domain socket can miss a thread that is
    /// just entering a blocking `read`. That thread then sleeps until the peer
    /// closes, and `finish()` with it. So no call here blocks without a limit.
    private static let closeCheckInterval: Int32 = 100

    private func read(exactly count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var buffer = [UInt8](repeating: 0, count: count)
        var offset = 0
        while offset < count {
            guard !state.withLock({ $0.isClosed }) else { throw DTXError.connectionClosed }
            let received = buffer.withUnsafeMutableBytes { raw in
                recv(socket, raw.baseAddress!.advanced(by: offset), count - offset, MSG_DONTWAIT)
            }
            if received > 0 {
                offset += received
                continue
            }
            guard received < 0, errno == EAGAIN || errno == EINTR else { throw DTXError.connectionClosed }
            var waiting = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, Self.closeCheckInterval) >= 0 || errno == EINTR else {
                throw DTXError.connectionClosed
            }
        }
        return Data(buffer)
    }

    /// The loop occupies its thread for the life of the session, so it has its
    /// own. The cooperative pool has one thread for each core: some sessions
    /// there would stop all tasks of the process.
    private func startReading() {
        let reader = Task.detached(priority: .userInitiated) { [self] in
            await withCheckedContinuation { ended in
                let thread = Thread { [self] in
                    readMessages()
                    ended.resume()
                }
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        }
        state.withLock { $0.reader = reader }
    }

    /// Returns when the connection closes.
    private func readMessages() {
        while true {
            do {
                let (header, payload) = try readMessage()
                guard header.isReply else {
                    try receive(header, payload)
                    continue
                }
                let reply = payload.isEmpty
                    ? DTXFraming.Reply(returnValue: nil, auxiliaryValues: [])
                    : try DTXFraming.decodePayload(payload)
                resume(identifier: header.identifier, with: .success(reply))
            } catch {
                return close(because: error)
            }
        }
    }

    private func receive(_ header: DTXFraming.Header, _ payload: Data) throws {
        guard let onEvent else { return }
        if header.expectsReply != 0 { try write(DTXFraming.encodeAcknowledgement(of: header)) }
        guard !payload.isEmpty else { return }
        onEvent(.success(try DTXFraming.decodeEvent(payload)))
    }

    private func readMessage() throws -> (DTXFraming.Header, Data) {
        var payload = Data()
        var header = DTXFraming.Header()
        header.fragmentCount = .max

        while header.fragmentID < header.fragmentCount - 1 {
            guard let decoded = DTXFraming.Header(decoding: try read(exactly: DTXFraming.headerSize)) else {
                throw DTXError.connectionClosed
            }
            header = decoded
            // The lead fragment of a split message carries sizing only.
            if header.fragmentCount > 1, header.fragmentID == 0 { continue }
            payload.append(try read(exactly: Int(header.length)))
        }
        return (header, payload)
    }

    private func resume(identifier: UInt32, with result: Result<DTXFraming.Reply, Error>) {
        let continuation = state.withLock { $0.pending.removeValue(forKey: identifier) }
        continuation?.resume(with: result)
    }
}
