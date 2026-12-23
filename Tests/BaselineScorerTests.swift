// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

/// Runs the Python tests of `e2e/baseline`, so that `make test` and CI cover
/// the scorer. They need no device.
@Suite("Baseline Scorer Tests")
struct BaselineScorerTests {
    @Test("the Python unit tests pass")
    func pythonTests() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-m", "unittest", "discover", "-s", "e2e/baseline/tests"]
        process.currentDirectoryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        process.environment = ProcessInfo.processInfo.environment
            .merging(["PYTHONDONTWRITEBYTECODE": "1"]) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(String(decoding: output, as: UTF8.self))")
    }
}
