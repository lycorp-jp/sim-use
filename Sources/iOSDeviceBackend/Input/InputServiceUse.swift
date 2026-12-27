// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Counts the inputs that sim-use sent to one process of `dtuhidd`, the input
/// service of a physical device. Each connection makes the service slower:
/// after about 200 a swipe gets gaps, and after about 450 short taps get lost
/// while each command still succeeds. Other clients are not counted.
/// Measurements: docs/ai/067-device-input-helper/002-coordinate-input.md
struct InputServiceUse: Codable, Equatable {
    static let advisoryCount = 150

    let pid: Int
    var count: Int

    /// Adds one input. A new process of the service starts again at one.
    /// Commands that run at the same time can lose a count, which does no harm.
    static func record(pid: Int, udid: String, home: URL = OutlineCache.homeDirectory) throws -> InputServiceUse {
        let directory = OutlineCache.directory(for: udid, home: home)
        let file = directory.appendingPathComponent("input-service.json")
        var use = (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file))) ?? InputServiceUse(pid: pid, count: 0)
        if use.pid != pid { use = InputServiceUse(pid: pid, count: 0) }
        use.count += 1
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(use).write(to: file, options: .atomic)
        return use
    }

    func advisory(udid: String) -> CommandAdvisory? {
        guard count >= Self.advisoryCount else { return nil }
        return CommandAdvisory(kind: .inputServiceWorn, message: """
        sim-use sent \(count) inputs to the present input service of the device. It gets slower with each one, and later loses short taps although the command succeeds. A restart repairs it, but interrupts other programs that use it, such as Device Hub:
        xcrun devicectl device process signal --signal SIGKILL --pid \(pid) --device \(udid)
        It starts again with the next input.
        """)
    }
}
