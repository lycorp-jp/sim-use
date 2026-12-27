// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Shells out to `xcrun devicectl` (CoreDevice) for capabilities the
/// accessibility audit channel does not offer — currently screen capture.
///
/// Unlike the audit channel, CoreDevice capture is not limited to
/// development-signed foreground apps: it captures whatever is on screen,
/// including SpringBoard and system apps. Device *selection* still goes
/// through `DeviceSession.resolveDevice` so every `ios-device` verb sees the
/// same device set and errors; only the capture itself runs over CoreDevice.
enum Devicectl {
    struct Failure: Error, LocalizedError, CustomStringConvertible {
        let message: String
        var errorDescription: String? { message }
        var description: String { message }
    }

    /// Argument vector for a screenshot capture, separated from the spawn so
    /// tests can pin the invocation without a device. `--quiet` suppresses
    /// devicectl's own progress output; the verb prints its own confirmation.
    static func screenshotArguments(deviceIdentifier: String, destination: URL) -> [String] {
        [
            "devicectl", "device", "capture", "screenshot",
            "--device", deviceIdentifier,
            "--destination", destination.path,
            "--timeout", "30",
            "--quiet",
        ]
    }

    /// The answer of `devicectl device info NAME`, as JSON.
    static func info(_ name: String, udid: String) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sim-use-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try run(arguments: ["devicectl", "device", "info", name, "--device", udid, "--timeout", "10", "--quiet", "--json-output", file.path])
        return try Data(contentsOf: file)
    }

    /// Runs devicectl and fails with its stderr on a non-zero exit.
    /// `executablePath` is injectable so tests can drive the drain and error
    /// mapping against `/bin/sh`; production uses the default `xcrun`.
    static func run(arguments: [String], executablePath: String = "/usr/bin/xcrun") throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let stderr = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderr
        let collectedErr = StreamCollector(pipe: stderr)

        do {
            try process.run()
        } catch {
            throw Failure(message: "could not spawn xcrun devicectl: \(error.localizedDescription)")
        }
        process.waitUntilExit()

        let errBuffer = collectedErr.finish()

        guard process.terminationStatus == 0 else {
            let err = (String(data: errBuffer, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(message: "xcrun devicectl exited \(process.terminationStatus)\(err.isEmpty ? "" : ": \(err)")")
        }
    }
}
