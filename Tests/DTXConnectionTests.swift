// SPDX-License-Identifier: Apache-2.0
import Darwin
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
}
