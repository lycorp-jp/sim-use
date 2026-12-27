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

    static func perform(udid: String, options: ScrollOptions) async throws -> ScrollResult {
        do {
            // Only the reads before the first swipe can throw these errors: the
            // engine keeps those of a later read for its own message.
            return try await DeviceScreenReader.beforeTouch {
                try await DeviceScreenReader.withScreen(of: udid) { screen in
                    try await run(options, udid: udid, on: screen) { start, end in
                        _ = try await IOSDeviceInput.send(
                            .swipe(
                                from: DevicePoint(x: start.x, y: start.y), to: DevicePoint(x: end.x, y: end.y),
                                duration: 0.5, delta: 10),
                            udid: udid)
                    }
                }
            }
        } catch let unavailable as DeviceScreenReader.Unavailable {
            throw TargetCapabilityError.physicalIOS(
                verb: "scroll", reason: "it needs a read with positions, which is not available. \(unavailable.reason).",
                alternative: "Use `sim-use swipe` between two points, and look at the result with `sim-use screenshot`.")
        }
    }

    static func run(
        _ options: ScrollOptions, udid: String, on screen: DeviceScreenReader.Screen, home: URL = OutlineCache.homeDirectory,
        swipe: (CGPoint, CGPoint) async throws -> Void
    ) async throws -> ScrollResult {
        let end = ContinuousClock.now + .seconds(options.timeout ?? defaultTimeout)
        return try await ScrollEngine.run(
            options, udid: udid, quiet: IOSSimWaitCommand.defaultQuiet, home: home, defaultTimeout: defaultTimeout,
            fetch: { read in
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
            },
            swipe: swipe)
    }
}
