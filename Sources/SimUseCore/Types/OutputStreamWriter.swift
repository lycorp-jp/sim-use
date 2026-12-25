// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Writes what a command prints. Use it and not `FileHandle.write`, which
/// raises an Objective-C exception, and so ends the process with a crash, when
/// the reader has gone (`sim-use ui --json | jq '.data['`).
public enum OutputStreamWriter {
    /// A reader that has gone wants no more output, so the rest is dropped and
    /// the command keeps its own exit code: a tap that was sent must not look
    /// like one that failed. Any other failure loses output that somebody
    /// waits for, so it ends the process with an error.
    public static func write(_ data: Data, to handle: FileHandle = .standardOutput) {
        let code = writeAll(data, to: handle.fileDescriptor)
        guard code != 0, code != EPIPE, handle.fileDescriptor != STDERR_FILENO else { return }
        let reason = String(cString: strerror(code))
        _ = writeAll(
            Data("Error: The command ran, but its output could not be written: \(reason).\n".utf8), to: STDERR_FILENO)
        exit(1)
    }

    public static func write(_ text: String, to handle: FileHandle = .standardOutput) {
        write(Data(text.utf8), to: handle)
    }

    /// Returns 0, or the `errno` of the write that failed.
    static func writeAll(_ data: Data, to fileDescriptor: Int32) -> Int32 {
        // Without this the signal ends the process before the write can fail.
        signal(SIGPIPE, SIG_IGN)
        return data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(fileDescriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if count >= 0 {
                    offset += count
                } else if errno == EAGAIN {
                    // Another process can make a shared terminal or pipe non-blocking.
                    var descriptor = pollfd(fd: fileDescriptor, events: Int16(POLLOUT), revents: 0)
                    _ = poll(&descriptor, 1, -1)
                } else if errno != EINTR {
                    return errno
                }
            }
            return 0
        }
    }
}
