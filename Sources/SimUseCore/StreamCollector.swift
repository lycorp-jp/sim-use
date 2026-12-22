// SPDX-License-Identifier: Apache-2.0
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Drains a pipe into an in-memory buffer concurrently with the child
/// process. `finish()` detaches the readability handler and returns
/// the buffer accumulated so far — call it from the process's
/// `terminationHandler` to grab everything the child wrote up to its
/// own exit (and not whatever any inherited grandchild keeps writing
/// afterwards).
public final class StreamCollector: @unchecked Sendable {
    private let handle: FileHandle
    private let lock = NSLock()
    private var buffer = Data()
    private var done = false

    public convenience init(pipe: Pipe) {
        self.init(handle: pipe.fileHandleForReading)
    }

    /// `afterRead` is a test seam: it runs after a callback has taken
    /// bytes off the pipe and before they are recorded.
    init(handle: FileHandle, afterRead: (@Sendable () -> Void)? = nil) {
        self.handle = handle
        handle.readabilityHandler = { [weak self] fh in
            guard let self else { return }
            // Taking bytes off the pipe and recording them is one step under
            // the lock, so `finish()` never returns while a callback holds
            // bytes it has not recorded yet (review S6-002). A callback that
            // gets the lock after `finish()` reads nothing: `finish()` has
            // drained the pipe.
            self.lock.lock()
            guard !self.done else {
                self.lock.unlock()
                return
            }
            let chunk = fh.availableData
            afterRead?()
            self.buffer.append(chunk)
            self.lock.unlock()
            if chunk.isEmpty {
                // Pipe writer closed (real EOF). Detach so we stop
                // burning a dispatch source on an empty pipe.
                self.detach()
            }
        }
    }

    @discardableResult
    public func finish() -> Data {
        lock.lock()
        // The exit can be reported before the readability handler has run
        // for the child's last write, which is then still in the pipe. Read
        // what is there without blocking: an inherited grandchild may keep
        // the write end open, so a read to end-of-file could wait forever.
        if !done {
            buffer.append(Self.readAvailable(from: handle.fileDescriptor))
        }
        done = true
        let result = buffer
        lock.unlock()
        // Outside the lock: a callback waiting for it must not wait on us.
        detach()
        return result
    }

    private static func readAvailable(from fd: Int32) -> Data {
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return Data() }
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            guard count > 0 else { break }
            data.append(contentsOf: chunk[0..<count])
        }
        return data
    }

    private func detach() {
        handle.readabilityHandler = nil
    }
}
