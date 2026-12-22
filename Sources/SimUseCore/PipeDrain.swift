// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Collects what a child process writes to one pipe while the child runs.
///
/// Without a reader, a child that writes more than the pipe buffer (~64 KB)
/// blocks on its next `write(2)` and never exits.
///
/// The handler reads and stores a chunk under one lock. A handler that still
/// runs when the child exits can otherwise hold the last chunk while
/// `finish()` finds an empty pipe and returns without it.
public final class PipeDrain: @unchecked Sendable {
    public let pipe = Pipe()
    private let lock = NSLock()
    private var data = Data()

    public init() {
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.lock.withLock { self?.data.append(handle.availableData) }
        }
    }

    /// Everything the child wrote. Call this once, after the child exits.
    public func finish() -> Data {
        cancel()
        return lock.withLock {
            data.append(pipe.fileHandleForReading.readDataToEndOfFile())
            return data
        }
    }

    /// Stop reading without waiting for the end of the output.
    public func cancel() {
        pipe.fileHandleForReading.readabilityHandler = nil
    }
}
