// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// What an Android action does after it was sent: watch the screen until
/// it stops changing and compare it with the caller's last `ui`.
public enum AndroidActionSettle {
    /// The caller's last read, taken from the alias cache before the
    /// action is sent. It does not move while the screen is watched.
    public struct Baseline: Sendable {
        public let items: [OutlineDiff.Item]?
        public let snapshotId: String?
        public let appPackage: String?

        public static func read(udid: String) -> Baseline {
            guard let payload = try? OutlineCache.read(udid: udid) else {
                return Baseline(items: nil, snapshotId: nil, appPackage: nil)
            }
            return Baseline(
                items: payload.entries.map(OutlineDiff.Item.init),
                snapshotId: payload.snapshotId,
                appPackage: payload.appPackage
            )
        }
    }

    /// Never throws: the action has been sent. Only the last, stable read
    /// becomes the alias table, and only when its numbers are offered.
    public static func observe(
        udid: String,
        baseline: Baseline,
        withholdText: Bool = false,
        controller: AndroidDeviceController = AndroidDeviceController()
    ) async -> ActionObservation {
        let clock = ContinuousClock()
        let start = clock.now
        let last = LastRead()
        let result = await ActionSettle.observe(
            baseline: baseline.items,
            settings: ActionSettle.Settings(quiet: AndroidWaitCommand.defaultQuiet, withholdText: withholdText),
            now: { (clock.now - start).settleSeconds },
            sleep: { try await Task.sleep(for: .seconds($0)) },
            fetch: {
                let (root, outline, _) = try controller.observe(serial: udid)
                last.payload = OutlineCache.makePayload(outline: outline, udid: udid, appPackage: root.package)
                return WaitSnapshot(appLabel: outline.appLabel, entries: outline.entries)
            }
        )
        var observation = result.observation
        observation.baselineSnapshotId = baseline.snapshotId

        if let old = baseline.appPackage, let new = last.payload?.appPackage, old != new {
            observation.appChange = "\(old) -> \(new)"
            observation.aliasesUsable = false
            return observation
        }
        guard result.settled != nil, let payload = last.payload else { return observation }
        do {
            try OutlineCache.writePayload(payload, udid: udid)
            observation.snapshotId = payload.snapshotId
        } catch {
            // The printed numbers have no table behind them: take them
            // back, and drop the old table so that it is not used with
            // the numbers of this screen.
            OutlineCache.invalidate(udid: udid)
            observation.aliasesUsable = false
        }
        return observation
    }

    /// The payload of the latest read, kept beside the snapshot the
    /// engine compares.
    private final class LastRead: @unchecked Sendable {
        var payload: OutlineCache.Payload?
    }
}

private extension Duration {
    var settleSeconds: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
