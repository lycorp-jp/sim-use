// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
@testable import SimUseCore
import Darwin
import Foundation
import Testing

// The daemon reads a request on the main thread. Without a limit, a client
// that connected and sent nothing held up all other clients, `_stop`, SIGTERM
// and the idle exit until it went away.
//
// These tests give the daemon a short limit. They do not check how long
// something takes, because parallel tests can hold the main actor.

@Suite("DaemonServer — a client that does not send its request", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct DaemonSilentClientTests {
    private struct Ping: Decodable { let ok: Bool }

    private func withServer(
        idleTimeout: TimeInterval = 120, requestTimeout: Duration = .milliseconds(300),
        _ body: (String, Task<Void, any Error>) async throws -> Void
    ) async throws {
        let directory = URL(fileURLWithPath: "/tmp/sim-use-silent-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let paths = DaemonPaths(udid: "TEST-SILENT", baseDirectory: directory)
        try paths.ensureBaseDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = DaemonServer(
            udid: "TEST-SILENT", idleTimeout: idleTimeout, paths: paths, simUseVersion: nil,
            connectionIdentity: nil, requestTimeout: requestTimeout)
        let task = Task { try await server.run() }
        while !FileManager.default.fileExists(atPath: paths.socketURL.path) { try await Task.sleep(for: .milliseconds(10)) }
        do {
            try await body(paths.socketURL.path, task)
        } catch {
            await DaemonClient.stopDaemon(paths: paths, timeout: 5)
            throw error
        }
        await DaemonClient.stopDaemon(paths: paths, timeout: 5)
        try await task.value
    }

    private func answers(_ data: Data?) throws -> Bool {
        try JSONDecoder().decode(Ping.self, from: #require(data)).ok
    }

    /// What the daemon sends on `fd` until it closes the connection.
    private func rest(of fd: Int32) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: DaemonSocket.readLine(fd: fd)) }
        }
    }

    @Test("another client gets its answer, and the silent one is closed")
    func otherClient() async throws {
        try await withServer { path, _ in
            let silent = try DaemonSocket.connect(path: path)
            defer { Darwin.close(silent) }
            let other = try DaemonSocket.connect(path: path)
            defer { Darwin.close(other) }
            #expect(try answers(await sendDaemonRequest("_ping", on: other)))
            #expect(await rest(of: silent) == nil)
        }
    }

    @Test("a request without its end is not executed")
    func incompleteRequest() async throws {
        try await withServer { path, _ in
            let half = try DaemonSocket.connect(path: path)
            defer { Darwin.close(half) }
            // Complete JSON, but no newline.
            #expect(DaemonSocket.writeAll(fd: half, data: try JSONEncoder().encode(DaemonRequest(cmd: "_stop"))).ok)
            #expect(await rest(of: half) == nil)
            let other = try DaemonSocket.connect(path: path)
            defer { Darwin.close(other) }
            #expect(try answers(await sendDaemonRequest("_ping", on: other)))
        }
    }

    @Test("the limit is for the whole request, not for each byte")
    func slowClient() async throws {
        try await withServer { path, _ in
            let slow = try DaemonSocket.connect(path: path)
            defer { Darwin.close(slow) }
            let wasClosed = await withCheckedContinuation { continuation in
                Thread.detachNewThread {
                    // 20 s of a byte every 50 ms.
                    for _ in 0..<400 {
                        guard DaemonSocket.writeAll(fd: slow, data: Data(" ".utf8)).ok else {
                            return continuation.resume(returning: true)
                        }
                        usleep(50_000)
                    }
                    continuation.resume(returning: false)
                }
            }
            #expect(wasClosed)
        }
    }

    @Test("a request in two parts is executed")
    func twoParts() async throws {
        try await withServer(requestTimeout: .seconds(30)) { path, _ in
            let fd = try DaemonSocket.connect(path: path)
            defer { Darwin.close(fd) }
            let request = try JSONEncoder().encode(DaemonRequest(cmd: "_ping")) + Data("\n".utf8)
            #expect(DaemonSocket.writeAll(fd: fd, data: request.prefix(10)).ok)
            Thread.detachNewThread {
                usleep(200_000)
                DaemonSocket.writeAll(fd: fd, data: request.dropFirst(10))
            }
            #expect(try answers(await rest(of: fd)))
        }
    }

    @Test("_stop works")
    func stop() async throws {
        try await withServer { path, server in
            let silent = try DaemonSocket.connect(path: path)
            defer { Darwin.close(silent) }
            let other = try DaemonSocket.connect(path: path)
            defer { Darwin.close(other) }
            #expect(try answers(await sendDaemonRequest("_stop", on: other)))
            try await server.value
        }
    }

    @Test("the idle exit works while the silent client is still connected")
    func idleExit() async throws {
        try await withServer(idleTimeout: 0.5) { path, server in
            let silent = try DaemonSocket.connect(path: path)
            defer { Darwin.close(silent) }
            try await server.value
        }
    }

    @Test("a line without its newline is not a request", arguments: [false, true])
    func noNewline(atLimit: Bool) throws {
        var fds: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { fds.forEach { Darwin.close($0) } }
        let request = try JSONEncoder().encode(DaemonRequest(cmd: "_stop"))
        #expect(DaemonSocket.writeAll(fd: fds[0], data: request).ok)
        if !atLimit { shutdown(fds[0], SHUT_WR) }
        let limit = atLimit ? request.count : 1_000_000
        #expect(try DaemonSocket.readRequest(fd: fds[1], limit: limit, timeout: .seconds(30)) == nil)
    }

    @Test("the newline counts for the limit, also when the line arrives at once", arguments: [-1, 0, 1])
    func newlineAtLimit(spare: Int) throws {
        var fds: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { fds.forEach { Darwin.close($0) } }
        let request = try JSONEncoder().encode(DaemonRequest(cmd: "_stop"))
        let line = request + Data("\n".utf8)
        #expect(DaemonSocket.writeAll(fd: fds[0], data: line).ok)
        let read = try DaemonSocket.readRequest(fd: fds[1], limit: line.count + spare, timeout: .seconds(30))
        #expect(read == (spare < 0 ? nil : request))
    }

    /// A client that was suspended between the connect and the write finds its
    /// connection closed. The daemon is healthy, and a new one would take its
    /// socket and leave it running.
    @Test("a client whose write fails goes to the same daemon again, once", arguments: [1, 2])
    func writeAgain(dropped: Int) async throws {
        let directory = URL(fileURLWithPath: "/tmp/sim-use-silent-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let paths = DaemonPaths(udid: "TEST-SILENT", baseDirectory: directory)
        try paths.ensureBaseDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let listener = try DaemonSocket.listen(path: paths.socketURL.path)
        defer { Darwin.close(listener) }
        let flags = fcntl(listener, F_GETFL, 0)
        _ = fcntl(listener, F_SETFL, flags & ~O_NONBLOCK)
        try paths.writePidfile(getpid())
        Thread.detachNewThread {
            // The version probe, the dropped requests, and the one after them.
            for turn in 0...(dropped == 1 ? 2 : dropped) {
                let connection = Darwin.accept(listener, nil, nil)
                guard connection >= 0 else { return }
                if turn == 0 { _ = DaemonSocket.readLine(fd: connection) }
                if turn > dropped, DaemonSocket.readLine(fd: connection) != nil {
                    DaemonSocket.writeAll(fd: connection, data: Data("{\"ok\":true}\n".utf8))
                }
                Darwin.close(connection)
            }
        }
        // More than the socket holds, so the write cannot end before the close.
        func tap() async throws -> Data {
            try await DaemonClient.invoke(
                command: "tap", args: [String(repeating: "x", count: 4_000_000)], udid: "TEST-SILENT", baseDirectory: directory)
        }
        if dropped == 1 {
            #expect(String(decoding: try await tap(), as: UTF8.self) == "{\"ok\":true}")
        } else {
            let error = await #expect(throws: DaemonClientError.self) { try await tap() }
            guard case .notDelivered = error else {
                Issue.record("expected .notDelivered, got \(String(describing: error))")
                return
            }
            #expect(error?.description.contains("was not executed") == true)
            // No third connection.
            _ = fcntl(listener, F_SETFL, flags | O_NONBLOCK)
            #expect(Darwin.accept(listener, nil, nil) == -1)
        }
        #expect(paths.readPidfile() == getpid())
        #expect(FileManager.default.fileExists(atPath: paths.socketURL.path))
    }
}
