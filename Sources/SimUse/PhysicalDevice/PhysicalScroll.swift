// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import iOSDeviceBackend
import iOSSimBackend
import SimUseCore

/// `scroll` on a physical device, with the engine of the other platforms.
/// Work record: docs/ai/070-device-ui-with-frames/003-scroll-and-gesture.md
enum PhysicalScroll {
    /// A scroll takes 3 to 5 s here. In the time for a simulator, 15 s, a search
    /// would end after two or three of its six scrolls.
    static let defaultTimeout = 45.0

    typealias Open = (_ end: ContinuousClock.Instant, _ body: (DeviceScreenReader.Screen) async throws -> ScrollResult) async throws -> ScrollResult

    static func perform(udid: String, options: ScrollOptions) async throws -> ScrollResult {
        do {
            // Only the reads before the first swipe can throw these errors: the
            // engine keeps those of a later read for its own message.
            return try await DeviceScreenReader.beforeTouch {
                try await run(options, udid: udid, open: { end, body in
                    try await DeviceScreenReader.withScreen(of: udid, until: end, body)
                }, swipe: { start, end in
                    try await IOSDeviceInput.send(
                        .swipe(
                            from: DevicePoint(x: start.x, y: start.y), to: DevicePoint(x: end.x, y: end.y),
                            duration: 0.5, delta: 10),
                        udid: udid)
                })
            }
        } catch let unavailable as DeviceScreenReader.Unavailable {
            throw TargetCapabilityError.physicalIOS(
                verb: "scroll", reason: "it needs a read with positions, which is not available. \(unavailable.reason).",
                alternative: "Use `sim-use swipe` between two points, and look at the result with `sim-use screenshot`.")
        }
    }

    /// The time limit starts here, so it is also that of the state of the device.
    static func run(
        _ options: ScrollOptions, udid: String, open: Open, home: URL = OutlineCache.homeDirectory,
        swipe: @escaping (CGPoint, CGPoint) async throws -> CommandAdvisory?
    ) async throws -> ScrollResult {
        let budget = options.timeout ?? defaultTimeout
        let (start, end) = (ProcessInfo.processInfo.systemUptime, ContinuousClock.now + .seconds(budget))
        do {
            return try await open(end) { screen in
                // Each swipe gives all advisories again, with the present numbers.
                var advisory: CommandAdvisory?
                var result = try await ScrollEngine.run(
                    options, udid: udid, quiet: IOSSimWaitCommand.defaultQuiet, home: home, defaultTimeout: budget, start: start,
                    fetch: { try await read($0, udid: udid, on: screen, until: end) },
                    swipe: { from, to in
                        do {
                            advisory = try await swipe(from, to) ?? advisory
                        } catch let error as IOSDeviceInputError where !error.isOutcomeUnknown {
                            throw ScrollNotSent(error)
                        }
                    })
                result.commandAdvisory = advisory
                return result
            }
        } catch is DeviceScreenReader.TimeIsOver {
            throw ScrollEngine.timeoutBeforeStart(options, budget: budget)
        }
    }

    private static func read(
        _ read: ScrollRead, udid: String, on screen: DeviceScreenReader.Screen, until end: ContinuousClock.Instant
    ) async throws -> ScrollScreen {
        let now: PhysicalScreen
        do {
            now = try await PhysicalScreen.retrying(until: min(end, .now + .seconds(2))) {
                try await screen.session(until: end) { try await PhysicalScreen($0.snapshot()) }
            }
        } catch is DeviceScreenReader.TimeIsOver {
            throw ActionSettle.TimeIsOver()
        }
        return read.screen(
            outline: now.outline, udid: udid, region: IOSSimScrollCommand.scrollRegion(in: now.roots),
            orientation: now.snapshot.orientation?.rawValue, appPackage: nil, processID: now.roots.first?.pid,
            report: nil, isComplete: now.snapshot.isComplete)
    }
}
