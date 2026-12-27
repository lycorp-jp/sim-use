// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

@MainActor
public struct AccessibilityPoller {
    /// Supplies AX roots for resolution. `forceRefresh: false` may serve
    /// a cached snapshot; `true` (poll ticks) must fetch a fresh one so
    /// delayed elements become visible.
    public typealias RootsProvider = @MainActor (_ forceRefresh: Bool) async throws -> [AccessibilityElement]

    /// Roots plus the orientation calibration of the fetch that produced
    /// them, so HID consumers can transform the resolved UI-space center
    /// into the framebuffer space taps are dispatched in (issue #34).
    public typealias CalibratedRootsProvider = @MainActor (_ forceRefresh: Bool) async throws
        -> (roots: [AccessibilityElement], calibration: OrientationCalibration?)

    /// One read of the screen, also with the elements that a tap cannot reach.
    struct ScreenRead {
        var webCheck: WebTargetCheck?
        let roots: [AccessibilityElement]
        let calibration: OrientationCalibration?
        let leftOut: [AccessibilityElement]
        /// The size of the interface when the root element can have another one.
        let interfaceSize: (width: Double, height: Double)?

        init(
            roots: [AccessibilityElement], calibration: OrientationCalibration?, leftOut: [AccessibilityElement] = [],
            interfaceSize: (width: Double, height: Double)? = nil
        ) {
            self.roots = roots
            self.calibration = calibration
            self.leftOut = leftOut
            self.interfaceSize = interfaceSize
        }

        @MainActor init(_ result: AccessibilityFetcher.FetchResult) throws {
            var interfaceSize: (width: Double, height: Double)?
            // As in the outline: a rotated secondary display keeps its panel-portrait root frame.
            if case .secondary = result.routing { interfaceSize = result.calibration?.uiScreenSize() }
            self.init(
                roots: try AccessibilityFetcher.roots(of: result), calibration: result.calibration, leftOut: result.leftOut,
                interfaceSize: interfaceSize)
            webCheck = result.webCheck
        }
    }
    typealias ScreenProvider = @MainActor (_ forceRefresh: Bool) async throws -> ScreenRead

    /// A resolved element target together with the calibration to apply
    /// before handing the point to HID. `calibration` is nil when the
    /// roots provider did not calibrate (legacy providers).
    public struct ResolvedHIDTarget {
        public let target: AccessibilityTargetResolver.ResolvedTarget
        public let calibration: OrientationCalibration?

        /// UI-space center (what the user sees in the outline).
        public var ui: (x: Double, y: Double) { (x: target.x, y: target.y) }
        /// Framebuffer-space point to dispatch HID at.
        public var hid: (x: Double, y: Double) {
            calibration?.hidPoint(x: target.x, y: target.y) ?? ui
        }
        /// Resolution advisory merged with any calibration advisory.
        public var advisory: CommandAdvisory? {
            CommandAdvisory.merged([target.advisory, calibration?.advisory].compactMap { $0 })
        }
    }

    public static func resolveWithPolling(
        query: AccessibilityQuery,
        simulatorUDID: String,
        waitTimeout: TimeInterval,
        pollInterval: TimeInterval,
        elementType: String? = nil,
        frameFilter: AccessibilityTargetResolver.FrameFilter? = nil,
        rootsProvider: RootsProvider? = nil,
        logger: SimUseLogger
    ) async throws -> (x: Double, y: Double) {
        let target = try await resolveWithPollingTarget(
            query: query,
            simulatorUDID: simulatorUDID,
            waitTimeout: waitTimeout,
            pollInterval: pollInterval,
            elementType: elementType,
            frameFilter: frameFilter,
            rootsProvider: rootsProvider,
            logger: logger
        )
        return (x: target.x, y: target.y)
    }

    public static func resolveWithPollingTarget(
        query: AccessibilityQuery,
        simulatorUDID: String,
        waitTimeout: TimeInterval,
        pollInterval: TimeInterval,
        elementType: String? = nil,
        frameFilter: AccessibilityTargetResolver.FrameFilter? = nil,
        rootsProvider: RootsProvider? = nil,
        logger: SimUseLogger
    ) async throws -> AccessibilityTargetResolver.ResolvedTarget {
        let adapted: CalibratedRootsProvider? = rootsProvider.map { provider in
            { force in (roots: try await provider(force), calibration: nil) }
        }
        return try await resolveWithPollingHIDTarget(
            query: query,
            simulatorUDID: simulatorUDID,
            waitTimeout: waitTimeout,
            pollInterval: pollInterval,
            elementType: elementType,
            frameFilter: frameFilter,
            rootsProvider: adapted,
            logger: logger
        ).target
    }

    public static func resolveWithPollingHIDTarget(
        query: AccessibilityQuery,
        simulatorUDID: String,
        waitTimeout: TimeInterval,
        pollInterval: TimeInterval,
        elementType: String? = nil,
        frameFilter: AccessibilityTargetResolver.FrameFilter? = nil,
        rootsProvider: CalibratedRootsProvider? = nil,
        deepRead: DeepReadMode = .off,
        touch: AccessibilityTargetResolver.TouchPolicy = .center,
        logger: SimUseLogger
    ) async throws -> ResolvedHIDTarget {
        try await resolveWithPollingHIDTarget(
            query: query,
            simulatorUDID: simulatorUDID,
            waitTimeout: waitTimeout,
            pollInterval: pollInterval,
            elementType: elementType,
            frameFilter: frameFilter,
            screenProvider: rootsProvider.map { provider in
                { force in
                    let (roots, calibration) = try await provider(force)
                    return ScreenRead(roots: roots, calibration: calibration, interfaceSize: turnedSize(of: roots, calibration))
                }
            },
            deepRead: deepRead,
            touch: touch,
            logger: logger
        )
    }

    static func resolveWithPollingHIDTarget(
        query: AccessibilityQuery,
        simulatorUDID: String,
        waitTimeout: TimeInterval,
        pollInterval: TimeInterval,
        elementType: String? = nil,
        frameFilter: AccessibilityTargetResolver.FrameFilter? = nil,
        screenProvider: ScreenProvider?,
        deepRead: DeepReadMode = .off,
        touch: AccessibilityTargetResolver.TouchPolicy = .center,
        logger: SimUseLogger
    ) async throws -> ResolvedHIDTarget {
        // Non-batch callers pass no provider and keep the historical
        // fetch-every-time behaviour; batch passes the BatchContext cache.
        let readScreen: ScreenProvider = screenProvider ?? { _ in
            try ScreenRead(await AccessibilityFetcher.fetchAccessibilityInfo(
                for: simulatorUDID, logger: logger, includeRaw: false, deepRead: deepRead))
        }

        func resolve(forceRefresh: Bool) async throws -> ResolvedHIDTarget {
            let screen = try await readScreen(forceRefresh)
            // `leftOut` has no root element to measure a relative bound against.
            let filter = try AccessibilityTargetResolver.absolute(frameFilter, in: screen.roots)
            func target(in roots: [AccessibilityElement]) throws -> AccessibilityTargetResolver.ResolvedTarget {
                try AccessibilityTargetResolver.resolveTarget(roots: roots, query: query, elementType: elementType, frameFilter: filter, touch: touch)
            }
            func isLeftOut() -> Bool {
                do {
                    _ = try target(in: screen.leftOut)
                    return true
                } catch ElementResolutionError.multipleMatches {
                    return true
                } catch {
                    return false
                }
            }
            do {
                let found = try target(in: screen.roots)
                if let place = offScreen(found, in: screen) { throw ElementResolutionError.offScreen(query, place) }
                if let element = found.webElement, let point = try await screen.webCheck?.point(for: element, query: query) {
                    var verified = AccessibilityTargetResolver.ResolvedTarget(
                        x: point.x, y: point.y, advisory: found.advisory, element: found.element, frame: found.frame)
                    verified.sideToolbar = found.sideToolbar
                    return ResolvedHIDTarget(target: verified, calibration: screen.calibration)
                }
                return ResolvedHIDTarget(target: found, calibration: screen.calibration)
            } catch ElementResolutionError.notFound(let kind, let value, _, _, _) where isLeftOut() {
                throw ElementResolutionError.outOfReach(kind: kind, value: value)
            }
        }

        do {
            return try await resolve(forceRefresh: false)
        } catch let error as ElementResolutionError where error.isRetryableDuringWait && waitTimeout > 0 {
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(waitTimeout)

            var lastError = error
            while clock.now < deadline {
                logger.info().log("Element not resolved (\(lastError.waitReason)), retrying in \(pollInterval)s…")
                try await HostWait.poll(for: .seconds(pollInterval))

                do {
                    return try await resolve(forceRefresh: true)
                } catch let retryError as ElementResolutionError where retryError.isRetryableDuringWait {
                    lastError = retryError
                    continue
                }
            }

            throw lastError
        }
    }

    /// The display is not known in a batch. On a rotated secondary display,
    /// the calibration has the size of the root element with its sides swapped.
    static func turnedSize(
        of roots: [AccessibilityElement], _ calibration: OrientationCalibration?
    ) -> (width: Double, height: Double)? {
        let root = OutlineFormatter.screenFrame(of: roots)
        guard let size = calibration?.uiScreenSize(), root.width != root.height,
              abs(size.width - Double(root.height)) <= 1, abs(size.height - Double(root.width)) <= 1 else { return nil }
        return size
    }

    private static func offScreen(
        _ target: AccessibilityTargetResolver.ResolvedTarget, in screen: ScreenRead
    ) -> OffScreenTarget? {
        let frame = target.frame
        return OffScreenTarget(
            point: (target.x, target.y),
            frame: Outline.Frame(
                x: Int(frame.x.rounded()), y: Int(frame.y.rounded()),
                width: Int(frame.width.rounded()), height: Int(frame.height.rounded())),
            screen: OutlineFormatter.screenFrame(of: screen.roots, screenSize: screen.interfaceSize))
    }
}
