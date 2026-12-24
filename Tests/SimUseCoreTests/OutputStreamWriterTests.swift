// SPDX-License-Identifier: Apache-2.0
import Foundation
@testable import SimUseCore
import Testing

@Suite("Output stream writer")
struct OutputStreamWriterTests {
    @Test("a reader that has gone does not end the process")
    func closedReader() throws {
        let pipe = Pipe()
        try pipe.fileHandleForReading.close()
        #expect(OutputStreamWriter.writeAll(Data("text".utf8), to: pipe.fileHandleForWriting.fileDescriptor) == EPIPE)
        OutputStreamWriter.write("text", to: pipe.fileHandleForWriting)
    }

    @Test("a reader gets output that is larger than a pipe", arguments: [false, true])
    func largeOutput(nonBlocking: Bool) async throws {
        let pipe = Pipe()
        let writeEnd = pipe.fileHandleForWriting.fileDescriptor
        if nonBlocking { _ = fcntl(writeEnd, F_SETFL, fcntl(writeEnd, F_GETFL) | O_NONBLOCK) }
        let data = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 / 7) })
        // The write blocks its thread, so the reader needs one that is not of the concurrency pool.
        let (received, continuation) = AsyncStream.makeStream(of: Data.self)
        Thread.detachNewThread {
            // The writer fills the pipe before the first read.
            Thread.sleep(forTimeInterval: 0.1)
            continuation.yield(pipe.fileHandleForReading.readDataToEndOfFile())
            continuation.finish()
        }
        #expect(OutputStreamWriter.writeAll(data, to: writeEnd) == 0)
        try pipe.fileHandleForWriting.close()
        #expect(await received.first { _ in true } == data)
    }
}
