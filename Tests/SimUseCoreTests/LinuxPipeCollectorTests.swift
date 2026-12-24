// SPDX-License-Identifier: Apache-2.0
#if os(Linux)
import Foundation
import Glibc
import XCTest
import SimUseCore

final class LinuxPipeCollectorTests: XCTestCase {
    func testHangupWaitsForReaderCancellation() throws {
        let pipe = Pipe()
        let collector = StreamCollector(pipe: pipe)
        let bytes = Data("last write".utf8)
        pipe.fileHandleForWriting.write(bytes)
        try pipe.fileHandleForWriting.close()

        // With no requested events, poll only reports hangup or errors.
        var reader = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: 0, revents: 0)
        XCTAssertEqual(poll(&reader, 1, 0), 0)
        XCTAssertEqual(collector.finish(), bytes)
        XCTAssertEqual(poll(&reader, 1, 5_000), 1)
        XCTAssertEqual(reader.revents, Int16(POLLHUP))
    }

    func testAbandoningACollectorAlsoReleasesTheWriter() throws {
        let pipe = Pipe()
        // A failed Process.run() leaves scope without calling finish().
        try withExtendedLifetime(StreamCollector(pipe: pipe)) {
            try pipe.fileHandleForWriting.close()
        }
        var reader = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: 0, revents: 0)
        XCTAssertEqual(poll(&reader, 1, 5_000), 1)
        XCTAssertEqual(reader.revents, Int16(POLLHUP))
    }
}
#endif
