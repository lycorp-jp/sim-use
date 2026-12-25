// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// The interface orientation in `simctl io <udid> enumerate` (docs/ai/059).
/// It takes about 0.15 s, and some seconds on a very busy Mac, so it is asked
/// only when nothing else decides.
enum SimctlOrientation {
    static let timeout: TimeInterval = 5

    /// Nil when simctl fails, is too slow, or does not name one orientation.
    static func read(udid: String, executable: [String] = ["/usr/bin/xcrun", "simctl"], timeout: TimeInterval = timeout) async -> DisplayOrientation? {
        // The wait blocks its thread for up to `timeout`. Not on the cooperative
        // pool: that has one thread for each core, and other work needs them.
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let data = try? Simctl.run(["io", udid, "enumerate"], timeout: timeout, executable: executable)
                continuation.resume(returning: data.flatMap { parse(String(decoding: $0, as: UTF8.self)) })
            }
        }
    }

    /// Only the integrated screens count: the TV and CarPlay screens are
    /// `Ambiguous`. The text does not tell which of two integrated screens
    /// hosts the app, so all of them must give the same orientation. On the
    /// iPhone Duo they do.
    static func parse(_ output: String) -> DisplayOrientation? {
        var isIntegrated = false
        var found: [DisplayOrientation?] = []
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "Screen ID": isIntegrated = false
            case "Screen Type":
                isIntegrated = parts[1] == "Integrated"
                if isIntegrated { found.append(nil) }
            case "UI Orientation" where isIntegrated:
                found[found.count - 1] = DisplayOrientation(rawValue: parts[1].lowercased().replacingOccurrences(of: " ", with: "-"))
            default: break
            }
        }
        guard let first = found.first, found.allSatisfy({ $0 == first }) else { return nil }
        return first
    }
}
