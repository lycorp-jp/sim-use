// SPDX-License-Identifier: Apache-2.0
import Foundation
import iOSDeviceBackend
import iOSSimBackend
import SimUseCore

/// What an action on a physical device does after it was sent, as
/// `IOSSimActionSettle` for a simulator. One read takes 0.3 to 2 seconds here,
/// and more on a long web page, so the limit is for each step: the state of the
/// device, the connection, and a read that has started.
/// Work record: docs/ai/070-device-ui-with-frames/002-actions.md
struct PhysicalActionSettle {
    typealias Reader = DeviceScreenReader

    /// Whether an action waits when the caller does not say it. With false, only
    /// an expected result is watched.
    static let isDefault = true

    /// Gives the screen before `end`, or throws `TimeIsOver`.
    typealias Open = (
        _ end: ContinuousClock.Instant, _ body: (Reader.Screen) async throws -> ActionObservation
    ) async throws -> ActionObservation

    let udid: String
    let baseline: ActionSettle.Baseline
    /// Seconds from the end of the action to the end of the last read. The end
    /// of the session can take 0.3 seconds more.
    var limit = 3.0
    var launch: (pid: Int, wait: LaunchedAppWait)?

    /// The caller's last read, before anything is sent. Nil when nothing is watched.
    static func begin(udid: String, options: SettleOptions, expectation: ActionExpectation? = nil) -> Self? {
        guard !options.noWait, isDefault || expectation != nil else { return nil }
        return Self(udid: udid, baseline: .read(udid: udid))
    }

    /// For an action that did not read the screen. Nil when the screen of this
    /// device cannot be read with positions at all.
    func observe(open: Open? = nil, home: URL = OutlineCache.homeDirectory) async -> ActionObservation? {
        let start = ContinuousClock.now
        let open = open ?? { try await Reader.withScreen(of: udid, until: $0, $1) }
        do {
            return try await open(start + .seconds(limit)) { await observe(on: $0, since: start, home: home) }
        } catch is Reader.TimeIsOver {
            return ActionObservation(
                outcome: .notSettled, seconds: Self.seconds(since: start), reads: 0, readError: ActionSettle.TimeIsOver().errorDescription)
        } catch let unavailable as Reader.Unavailable where !unavailable.isFault {
            return nil
        } catch {
            return ActionObservation(
                outcome: .unknown, seconds: Self.seconds(since: start), reads: 0,
                readError: (error as? Reader.Unavailable)?.reason ?? error.localizedDescription)
        }
    }

    /// Never throws: the action was sent.
    func observe(
        on screen: Reader.Screen, since start: ContinuousClock.Instant = .now, expecting: ExpectationWatch? = nil, home: URL = OutlineCache.homeDirectory
    ) async -> ActionObservation {
        let end = start + .seconds(limit + (expecting?.timeout ?? 0))
        let opened = Self.seconds(since: start)
        var last: PhysicalScreen?
        var hasWebPage = false
        var pid: Int?
        func read(_ isLast: Bool) async throws -> WaitSnapshot {
            return try await PhysicalScreen.retrying(until: end) {
                try await screen.session(until: end) { session in
                    pid = session.appPID
                    // Only a complete read can show an expected result. For the rest,
                    // one at the end is enough, and it costs too much for a web page.
                    if expecting == nil, !isLast || hasWebPage {
                        let movement = try await session.movement()
                        hasWebPage = movement.hasWebPage
                        return movement.waitSnapshot
                    }
                    let read = try await PhysicalScreen(session.snapshot())
                    last = read
                    return read.waitSnapshot
                }
            }
        }
        let sleep: (TimeInterval) async throws -> Void = { try await HostWait.poll(for: .seconds($0)) }
        var result = await ActionSettle.observe(
            baseline: baseline.items, highest: baseline.highest,
            settings: ActionSettle.Settings(quiet: IOSSimWaitCommand.defaultQuiet, timeout: max(limit - opened, 0.1), wholeScreen: launch != nil),
            expecting: expecting,
            now: { Self.seconds(since: start) },
            sleep: sleep,
            fetch: { isLast in
                do {
                    guard let launch else { return try await read(isLast) }
                    return try await launch.wait.read(now: { Self.seconds(since: start) }, sleep: sleep) {
                        let snapshot = try await read(isLast)
                        let front = snapshot.appLabel.isEmpty ? "another app" : snapshot.appLabel
                        return .init(screen: snapshot, front: front, isLaunchedApp: pid == launch.pid)
                    }
                } catch is Reader.TimeIsOver {
                    throw ActionSettle.TimeIsOver()
                } catch let unavailable as Reader.Unavailable {
                    throw CLIError(errorDescription: unavailable.reason)
                }
            }
        )
        result.observation.seconds += opened
        result.observation.reads += launch?.wait.skippedReads ?? 0
        return ActionSettle.conclude(
            result, baseline: baseline, payload: last?.payload(udid: udid), screen: last?.outline.text, udid: udid, home: home)
    }

    private static func seconds(since start: ContinuousClock.Instant) -> TimeInterval {
        (ContinuousClock.now - start) / .seconds(1)
    }
}
