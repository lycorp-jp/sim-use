// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Runs `xcrun simctl` for the app commands.
public enum Simctl {
    public struct Failure: Error {
        public let code: Int32
        /// The lines that tell the cause, without the domain and code.
        public let reason: String
    }

    public static let timeoutCode: Int32 = -1

    @discardableResult
    public static func run(
        _ arguments: [String], timeout: TimeInterval = 30, executable: [String] = ["/usr/bin/xcrun", "simctl"]
    ) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable[0])
        process.arguments = executable.dropFirst() + arguments
        let stdout = Pipe(), stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        let output = StreamCollector(pipe: stdout), errors = StreamCollector(pipe: stderr)
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        guard exited.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            _ = exited.wait(timeout: .now() + 0.5)
            throw Failure(code: timeoutCode, reason: "simctl did not answer in \(Int(timeout)) s. The result is unknown.")
        }
        let data = output.finish()
        guard process.terminationStatus == 0 else {
            throw Failure(code: process.terminationStatus, reason: reason(in: String(decoding: errors.finish(), as: UTF8.self)))
        }
        return data
    }

    /// simctl repeats its message, with a header for each underlying error.
    static func reason(in output: String) -> String {
        var lines: [String] = []
        for line in output.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) })
        where !line.isEmpty && !line.hasPrefix("An error was encountered") && !line.hasPrefix("Underlying error")
            && !line.hasPrefix("Unhandled error domain") && !line.hasPrefix("Simulator device failed to") && !lines.contains(line) {
            lines.append(line)
        }
        return lines.isEmpty ? output.trimmingCharacters(in: .whitespacesAndNewlines) : lines.joined(separator: " ")
    }

    /// Bundle ids of the installed apps, with the system apps.
    public static func installedApps(udid: String) throws -> [String] {
        let data = try run(["listapps", udid])
        let list = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        return list.map { Array($0.keys) } ?? []
    }
}
