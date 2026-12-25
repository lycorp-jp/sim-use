// SPDX-License-Identifier: Apache-2.0
@testable import SimUseCore
import ArgumentParser
import Darwin
import Foundation
import Testing

// Coverage for the request-level connection gate on the real
// `DaemonClient.invoke` path.
//
// The `_ping` gate restarts a daemon started for another connection,
// but its probe times out after 2 s. The daemon serves one connection
// at a time, so a busy daemon makes the probe inconclusive, and the
// business request used to run in that daemon anyway — against the
// adb server of the client that started it. Every business request now
// carries the identity `invoke` read at entry, and the daemon refuses
// one that does not match its own.

// MARK: - Fixtures

private func makeTempDirectory() throws -> URL {
    // Short /tmp path: sockaddr_un.sun_path is ~104 bytes.
    let dir = URL(fileURLWithPath: "/tmp/sim-use-ci-\(UUID().uuidString.prefix(6))", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// The connection identity the test's client currently computes for one
/// UDID. Read by `DaemonClient.connectionIdentityProvider` from whatever
/// thread runs `invoke`, so it is lock-protected.
private final class ClientConnection: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    init(_ value: String?) { self.value = value }

    var identity: String? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

@MainActor
private enum SlowCommandState {
    static var executeCount = 0
    static var started = false
    static var isHeld = false
    static var failuresRemaining = 0

    static func reset(failures: Int = 0) {
        executeCount = 0
        started = false
        isHeld = true
        failuresRemaining = failures
    }
}

/// Daemon-dispatchable command that runs while `SlowCommandState.isHeld`
/// and fails with a `transient_booting` message `failuresRemaining` times.
private struct FakeSlowCommand: SimUseExecutableCommand {
    struct Payload: Codable { var value: String }
    typealias ExecutionResult = Payload

    static let configuration = CommandConfiguration(commandName: "fake-slow")

    var jsonOutput: Bool { false }

    @MainActor
    func execute() async throws -> Payload {
        SlowCommandState.executeCount += 1
        SlowCommandState.started = true
        await wait { !SlowCommandState.isHeld }
        if SlowCommandState.failuresRemaining > 0 {
            SlowCommandState.failuresRemaining -= 1
            // Message shape matches DaemonErrorKind.classify's
            // transient_booting detection.
            throw CLIError(errorDescription: "Simulator is unavailable as it is not booted")
        }
        return Payload(value: "ok")
    }

    func format(_ result: Payload) -> CommandOutput { .line(result.value) }
}

/// Wait on the main queue, because `Task.sleep` needs a cooperative thread and
/// blocked clients can hold all of them. The limit only ends a stuck test.
@MainActor
@discardableResult
private func wait(until condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(60)
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { continuation.resume() }
        }
    }
    return true
}

/// True when a request with `text` waits in a connection of the in-process
/// daemon at `path`. A busy daemon accepts a connection at once and reads it later.
private func hasWaitingRequest(with text: String, at path: String) -> Bool {
    let descriptors = (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd")) ?? []
    return descriptors.compactMap(Int32.init).contains { fd in
        var address = sockaddr_un()
        var length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let isNamed = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) == 0 }
        }
        guard isNamed, address.sun_family == sa_family_t(AF_UNIX),
              withUnsafeBytes(of: address.sun_path, { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }) == path
        else { return false }
        var buffer = [UInt8](repeating: 0, count: 1024)
        let count = recv(fd, &buffer, buffer.count, MSG_PEEK | MSG_DONTWAIT)
        return count > 0 && String(decoding: buffer.prefix(count), as: UTF8.self).contains(text)
    }
}

// MARK: - Suite

// Serialised: DaemonServer installs process-wide signal sources, and the
// suite swaps the process-global command parser and identity provider.
@Suite("DaemonClient.invoke connection identity", .serialized)
@MainActor
struct DaemonClientConnectionIdentityTests {
    /// Give `udid` the client identity of `connection`, and keep the identities
    /// of other suites.
    private func withClientConnection(
        _ connection: ClientConnection, udid: String, body: () async throws -> Void
    ) async rethrows {
        let saved = DaemonClient.connectionIdentityProvider
        DaemonClient.connectionIdentityProvider = { candidate in
            candidate == udid ? connection.identity : saved?(candidate)
        }
        defer { DaemonClient.connectionIdentityProvider = saved }
        try await body()
    }

    @Test("A request whose identity probe times out behind a busy daemon is refused, not run")
    func busyDaemonRefusesOtherConnection() async throws {
        let tmp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let udid = "emulator-\(Int.random(in: 5554...5680))"
        SlowCommandState.reset()

        try await withParsedDaemon(
            udid: udid, baseDirectory: tmp, connectionIdentity: "adb=A", parser: { _ in FakeSlowCommand() }
        ) { paths in
            let pidBefore = paths.readPidfile()
            let running = Task {
                let fd = try DaemonSocket.connect(path: paths.socketURL.path)
                defer { Darwin.close(fd) }
                return try await sendDaemonRequest("fake-slow", connectionIdentity: "adb=A", on: fd)
            }
            #expect(await wait { SlowCommandState.started })

            try await withClientConnection(ClientConnection("adb=B"), udid: udid) {
                let refused = Task {
                    try await DaemonClient.invoke(command: "fake-slow", args: [], udid: udid, baseDirectory: tmp)
                }
                // `_ping` has no identity. So this is B's request, and the client
                // sends it only after its probe had no answer.
                let isSent = await wait { hasWaitingRequest(with: "adb=B", at: paths.socketURL.path) }
                SlowCommandState.isHeld = false
                #expect(isSent)
                do {
                    _ = try await refused.value
                    Issue.record("B's request must not run in A's daemon")
                } catch let error as DaemonClientError {
                    guard case .remote(let message, let kind, let hint) = error else {
                        Issue.record("expected .remote, got \(error)")
                        return
                    }
                    #expect(kind == .permanent)
                    #expect(message.contains("different device connection"))
                    #expect(!message.contains("adb=A") && !message.contains("adb=B"))
                    #expect(hint?.contains("daemon stop --udid \(udid)") == true)
                }
            }
            struct Reply: Decodable { let ok: Bool }
            let reply = try JSONDecoder().decode(Reply.self, from: #require(try await running.value))
            #expect(reply.ok)
            #expect(SlowCommandState.executeCount == 1)
            // The probe was inconclusive, so the daemon was not restarted.
            #expect(paths.readPidfile() == pidBefore)
        }
    }

    @Test("The transient_booting retry carries the identity read at invoke entry")
    func retryKeepsEntryIdentity() async throws {
        let tmp = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let udid = "emulator-\(Int.random(in: 5554...5680))"
        SlowCommandState.reset(failures: 1)

        try await withParsedDaemon(
            udid: udid, baseDirectory: tmp, connectionIdentity: "adb=A", parser: { _ in FakeSlowCommand() }
        ) { _ in
            let connection = ClientConnection("adb=A")
            try await withClientConnection(connection, udid: udid) {
                let request = Task {
                    try await DaemonClient.invoke(
                        command: "fake-slow", args: [], udid: udid, baseDirectory: tmp, transientRetryDelay: 0.05
                    )
                }
                // Switch the identity while the first attempt runs.
                let isStarted = await wait { SlowCommandState.started }
                connection.identity = "adb=B"
                SlowCommandState.isHeld = false
                #expect(isStarted)
                _ = try await request.value
            }
            #expect(SlowCommandState.executeCount == 2)
        }
    }
}
