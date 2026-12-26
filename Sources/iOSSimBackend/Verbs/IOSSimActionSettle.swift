// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// What an iOS Simulator action does after it was sent: watch the screen
/// until it stops changing and compare it with the caller's last `ui`.
public enum IOSSimActionSettle {
    /// SpringBoard owns the home screen and the alerts. The identifier of an icon is its label. A button of an alert has no identifier, or another one.
    static func isSystemAlert(app: String, entries: [Outline.Entry]) -> Bool {
        let buttons = entries.filter { $0.role == "Button" }
        return app == BundleIdentifierResolver.springBoardBundleId && !buttons.isEmpty && buttons.allSatisfy { $0.uniqueId != $0.label }
    }

    /// One action being watched: the baseline is taken when it is made,
    /// before the action is sent.
    public struct Watch: Sendable {
        let udid: String
        let baseline: ActionSettle.Baseline
        let wholeScreen: Bool

        /// How the screen is read, before and after the action.
        let deepRead: DeepReadMode

        /// The form of a read that is compared. The alias cache is not
        /// written, so a read before the action leaves the caller's `@N`.
        func snapshot(report: DeepReadReport?, outline: Outline, wanted: DeepReadMode? = nil) -> WaitSnapshot {
            WaitSnapshot(
                appLabel: outline.appLabel, entries: outline.entries, comparesDeepElements: false,
                isPartial: report?.isPartial(for: wanted ?? deepRead) == true,
                missesDeepElements: report.map { $0.outcome != .read } ?? false)
        }

        /// A fresh, complete read before the action.
        func readBefore(logger: SimUseLogger) async throws -> WaitSnapshot {
            let fetched = try await AccessibilityFetcher.fetchAccessibilityInfo(
                for: udid, logger: logger, includeRaw: false, deepRead: deepRead)
            return snapshot(report: fetched.deepRead, outline: IOSSimDescribeUICommand.render(fetched, udid: udid).outline)
        }

        /// Never throws: the action has been sent. The reads are the ones
        /// `ui` makes, and only the last, stable one becomes the alias
        /// table, when its numbers are offered.
        public func observe(
            withholdText: Bool = false, expecting: ExpectationWatch? = nil,
            launched: (app: String, pid: Int?, wait: LaunchedAppWait)? = nil, logger: SimUseLogger,
            inspectLastRead: (([AccessibilityElement], DisplayOrientation?) -> Void)? = nil
        ) async -> ActionObservation {
            let clock = ContinuousClock()
            let start = clock.now
            let last = LastRead()
            // `auto` does not read the deeper tree of a page without a sign of it.
            let deepRead = expecting?.needsDeeperTree == true ? .on : deepRead
            func read(_ complete: Bool) async throws -> (snapshot: WaitSnapshot, app: String, pid: Int?) {
                let fetched = try await AccessibilityFetcher.fetchAccessibilityInfo(
                    for: udid, logger: logger, includeRaw: false, deepRead: complete ? deepRead : .off)
                let (outline, appPackage, pid) = IOSSimDescribeUICommand.render(fetched, udid: udid) { tree in
                    if inspectLastRead != nil {
                        last.tree = tree
                        last.orientation = fetched.calibration?.orientation
                    }
                }
                last.screen = outline.text
                last.payload = OutlineCache.makePayload(
                    outline: outline,
                    udid: udid,
                    orientation: fetched.calibration?.orientation.rawValue,
                    appPackage: appPackage,
                    processID: pid,
                    deepRead: deepRead
                )
                return (snapshot(report: fetched.deepRead, outline: outline, wanted: deepRead), appPackage, pid)
            }
            let sleep: (TimeInterval) async throws -> Void = { try await HostWait.poll(for: .seconds($0)) }
            var result = await ActionSettle.observe(
                baseline: baseline.items,
                highest: baseline.highest,
                settings: ActionSettle.Settings(quiet: IOSSimWaitCommand.defaultQuiet, withholdText: withholdText, wholeScreen: wholeScreen),
                expecting: expecting,
                now: { (clock.now - start).settleSeconds - (launched?.wait.waited ?? 0) },
                sleep: sleep,
                fetch: { complete in
                    guard let launched else { return try await read(complete).snapshot }
                    return try await launched.wait.read(now: { (clock.now - start).settleSeconds }, sleep: sleep) {
                        let (snapshot, app, pid) = try await read(complete)
                        return .init(
                            screen: snapshot, front: app.isEmpty ? snapshot.appLabel : app,
                            isLaunchedApp: app == launched.app || (pid != nil && pid == launched.pid),
                            isSystemAlert: isSystemAlert(app: app, entries: snapshot.entries))
                    }
                }
            )
            if let launched {
                result.observation.seconds += launched.wait.waited
                result.observation.reads += launched.wait.skippedReads
            }
            last.inspect(for: result.observation.outcome, inspectLastRead)
            return ActionSettle.conclude(result, baseline: baseline, payload: last.payload, screen: last.screen, udid: udid)
        }
    }

    /// Nil with `--no-wait`. `deepRead` replaces the mode of the last read.
    public static func begin(udid: String, options: SettleOptions, deepRead: DeepReadMode? = nil, wholeScreen: Bool = false) -> Watch? {
        guard !options.noWait else { return nil }
        let baseline = ActionSettle.Baseline.read(udid: udid)
        // Another way to read would show differences that the action did not make.
        return Watch(udid: udid, baseline: baseline, wholeScreen: wholeScreen, deepRead: deepRead ?? baseline.deepRead ?? .auto)
    }

    /// The cache form and the text of the latest read, kept beside the
    /// snapshot the engine compares.
    final class LastRead: @unchecked Sendable {
        var tree: [AccessibilityElement] = []
        var orientation: DisplayOrientation?
        var payload: OutlineCache.Payload?
        var screen: String?

        func inspect(for outcome: ActionObservation.Outcome, _ body: (([AccessibilityElement], DisplayOrientation?) -> Void)?) {
            // A deadline can leave a usable last tree. A read error can leave a stale one.
            guard outcome != .unknown else { return }
            body?(tree, orientation)
        }
    }
}

private extension Duration {
    var settleSeconds: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
