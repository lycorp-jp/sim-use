// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// What an Android action does after it was sent: watch the screen until
/// it stops changing and compare it with the caller's last `ui`.
public enum AndroidActionSettle {
    /// One action being watched: the baseline is taken when it is made,
    /// before the action is sent.
    public struct Watch: Sendable {
        let udid: String
        let baseline: ActionSettle.Baseline
        let wholeScreen: Bool

        /// Nil when nothing is expected. A fresh read that does not write
        /// the alias cache: the caller's `@N` stay as they are.
        public func expect(
            _ expectation: ActionExpectation?,
            controller: AndroidDeviceController = AndroidDeviceController()
        ) throws -> ExpectationWatch? {
            guard let expectation else { return nil }
            let outline = try controller.observe(serial: udid).outline
            return try expectation.begin(before: WaitSnapshot(appLabel: outline.appLabel, entries: outline.entries))
        }

        /// Never throws: the action has been sent. Only the last, stable
        /// read becomes the alias table, and only when its numbers are
        /// offered.
        public func observe(
            withholdText: Bool = false,
            expecting: ExpectationWatch? = nil,
            launched: (package: String, wait: LaunchedAppWait)? = nil,
            controller: AndroidDeviceController = AndroidDeviceController()
        ) async -> ActionObservation {
            let clock = ContinuousClock()
            let start = clock.now
            let last = LastRead()
            func read() throws -> (snapshot: WaitSnapshot, package: String) {
                let frame = try controller.observe(serial: udid)
                let outline = frame.outline
                last.screen = outline.text
                last.payload = OutlineCache.makePayload(outline: outline, udid: udid, appPackage: frame.root.package)
                return (WaitSnapshot(appLabel: outline.appLabel, entries: outline.entries), frame.root.package)
            }
            let sleep: (TimeInterval) async throws -> Void = { try await HostWait.poll(for: .seconds($0)) }
            var result = await ActionSettle.observe(
                baseline: baseline.items,
                highest: baseline.highest,
                settings: ActionSettle.Settings(quiet: AndroidWaitCommand.defaultQuiet, withholdText: withholdText, wholeScreen: wholeScreen),
                expecting: expecting,
                now: { (clock.now - start).settleSeconds - (launched?.wait.waited ?? 0) },
                sleep: sleep,
                fetch: { _ in
                    guard let launched else { return try read().snapshot }
                    return try await launched.wait.read(now: { (clock.now - start).settleSeconds }, sleep: sleep) {
                        let (snapshot, package) = try read()
                        return .init(screen: snapshot, front: package, isLaunchedApp: package == launched.package,
                            isSystemAlert: package.hasSuffix(".permissioncontroller"))
                    }
                }
            )
            if let launched {
                result.observation.seconds += launched.wait.waited
                result.observation.reads += launched.wait.skippedReads
            }
            return ActionSettle.conclude(result, baseline: baseline, payload: last.payload, screen: last.screen, udid: udid)
        }
    }

    /// Nil with `--no-wait`.
    public static func begin(udid: String, options: SettleOptions, wholeScreen: Bool = false) -> Watch? {
        options.noWait ? nil : Watch(udid: udid, baseline: .read(udid: udid), wholeScreen: wholeScreen)
    }

    /// The cache form and the text of the latest read, kept beside the
    /// snapshot the engine compares.
    private final class LastRead: @unchecked Sendable {
        var payload: OutlineCache.Payload?
        var screen: String?
    }
}

private extension Duration {
    var settleSeconds: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
