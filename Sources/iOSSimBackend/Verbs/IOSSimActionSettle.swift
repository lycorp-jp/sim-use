// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// What an iOS Simulator action does after it was sent: watch the screen
/// until it stops changing and compare it with the caller's last `ui`.
public enum IOSSimActionSettle {
    /// One action being watched: the baseline is taken when it is made,
    /// before the action is sent.
    public struct Watch: Sendable {
        let udid: String
        let baseline: ActionSettle.Baseline
        let wholeScreen: Bool

        /// Never throws: the action has been sent. The reads are the ones
        /// `ui` makes, and only the last, stable one becomes the alias
        /// table, when its numbers are offered.
        public func observe(withholdText: Bool = false, logger: SimUseLogger) async -> ActionObservation {
            let clock = ContinuousClock()
            let start = clock.now
            let last = LastRead()
            // Another way to read would show differences that the action did not make.
            let deepRead = baseline.deepRead ?? .auto
            let result = await ActionSettle.observe(
                baseline: baseline.items,
                highest: baseline.highest,
                settings: ActionSettle.Settings(quiet: IOSSimWaitCommand.defaultQuiet, withholdText: withholdText, wholeScreen: wholeScreen),
                now: { (clock.now - start).settleSeconds },
                sleep: { try await HostWait.poll(for: .seconds($0)) },
                fetch: { complete in
                    let fetched = try await AccessibilityFetcher.fetchAccessibilityInfo(
                        for: udid, logger: logger, includeRaw: false, deepRead: complete ? deepRead : .off)
                    let (outline, appPackage, pid) = IOSSimDescribeUICommand.render(fetched, udid: udid)
                    last.screen = outline.text
                    last.payload = OutlineCache.makePayload(
                        outline: outline,
                        udid: udid,
                        orientation: fetched.calibration?.orientation.rawValue,
                        appPackage: appPackage,
                        processID: pid,
                        deepRead: deepRead
                    )
                    return WaitSnapshot(
                        appLabel: outline.appLabel, entries: outline.entries, comparesDeepElements: false,
                        isPartial: fetched.deepRead?.isPartial(for: deepRead) == true)
                }
            )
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
