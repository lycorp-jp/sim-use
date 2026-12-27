// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Counts the helper processes that sent input to one process of `dtuhidd`, the
/// input service of a physical device. Each one makes the service slower:
/// after about 200 a swipe gets gaps, and after about 450 short taps get lost
/// while each command still succeeds. Many inputs of one process do no harm.
/// Other clients are not counted.
/// Measurements: docs/ai/067-device-input-helper/003-resident-helper.md
struct InputServiceUse: Codable, Equatable {
    static let advisoryCount = 150

    let pid: Int
    var count: Int

    /// Adds one helper process if `isNewHelper`. A new process of the service starts again.
    /// Commands that run at the same time can lose a count, which does no harm.
    static func record(pid: Int, isNewHelper: Bool, udid: String, home: URL = OutlineCache.homeDirectory) throws -> InputServiceUse {
        let directory = OutlineCache.directory(for: udid, home: home)
        let file = directory.appendingPathComponent("input-service.json")
        var use = (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file))) ?? InputServiceUse(pid: pid, count: 0)
        if use.pid != pid { use = InputServiceUse(pid: pid, count: 0) }
        guard isNewHelper else { return use }
        use.count += 1
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(use).write(to: file, options: .atomic)
        return use
    }

    func advisory(udid: String) -> CommandAdvisory? {
        guard count >= Self.advisoryCount else { return nil }
        return CommandAdvisory(kind: .inputServiceWorn, message: """
        sim-use connected \(count) times to the present input service of the device. It gets slower with each connection, and later loses short taps although the command succeeds. A restart repairs it, but interrupts other programs that use it, such as Device Hub:
        xcrun devicectl device process signal --signal SIGKILL --pid \(pid) --device \(udid)
        It starts again with the next input.
        """)
    }
}
