// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import FBControlCore
import FBSimulatorControl
import SimUseCore

/// iOS Simulator backend for the `tap` verb. Mirrors the flag surface
/// of top-level `Tap` and is also reachable directly as
/// `sim-use ios tap`. The top-level command resolves the target
/// platform via `PlatformRouter` and forwards iOS UDIDs through here.
public struct IOSSimTapCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "tap",
        abstract: "Tap on a specific point on the screen, or locate an element by accessibility and tap it."
    )

    @Argument(help: ArgumentHelp(
        "Shortcut alias for the element to tap. `@N` selects the N-th entry of the most recent `describe-ui` snapshot; `#N` selects the N-th cell of the dominant detected list; `#N@M` selects the N-th cell of the M-th list (1-indexed, M=1 = dominant); `#<id>` resolves an AXUniqueId via the live AX tree. Exclusive with --point/-x/-y and --id/--label/--value.",
        valueName: "alias"
    ))
    public var alias: String?

    @OptionGroup public var targeting: TapTargetingOptions

    @Option(
        name: .customLong("duration"),
        help: ArgumentHelp(
            "How long to hold the touch between down and up in seconds. Default for a single-finger tap on an iOS simulator: 0.03, because controls such as UISwitch (`CheckBox` in the outline) ignore a touch that is down for no time. Pass 0 for a single combined HID event."
        )
    )
    public var duration: Double?

    @OptionGroup public var timing: TapTimingOptions

    @OptionGroup public var multiTouch: MultiTouchOptions

    @OptionGroup public var deepRead: DeepReadOptions

    @OptionGroup public var settle: SettleOptions

    @OptionGroup public var expect: ExpectOptions

    @OptionGroup public var device: DeviceOptions

    @OptionGroup public var json: JSONOutputOptions

    public var jsonOutput: Bool { json.enabled }

    public init() {}

    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
    }

    public var simulatorUDIDForDaemon: String? { device.resolved }

    public var frameFilter: AccessibilityTargetResolver.FrameFilter? {
        Self.frameFilter(from: targeting)
    }

    static func frameFilter(from targeting: TapTargetingOptions) -> AccessibilityTargetResolver.FrameFilter? {
        // Validation guarantees parse success; force-try keeps the
        // execution path free of throws-only-for-validate branches.
        let filter = (try? AccessibilityTargetResolver.FrameFilter(specs: targeting.frameSpecs)) ?? .init()
        return filter.isEmpty ? nil : filter
    }

    public struct ExecutionResult: Codable, CommandAdvisoryProviding, ActionFailureProviding {
        /// Dispatch coordinates. Present on simulator and Android
        /// results; nil on physical-iOS results — the audit channel has
        /// no geometry, so a routed physical tap reports the matched
        /// element instead (the four fields below, nil here otherwise).
        public let x: Double?
        public let y: Double?
        public let action: String?
        public let role: String?
        public let label: String?
        public let identifier: String?
        /// "physical" on physical-iOS results; absent otherwise.
        /// Additive key so agents can detect the degraded shape without
        /// probing for missing coordinates.
        public let kind: String?
        /// Excluded from the encoded `data` payload via `CodingKeys`
        /// (the default value keeps decode synthesis working) — the
        /// envelope hoists it to the top-level `advisory` key. See
        /// `CommandAdvisoryProviding` for the contract.
        public var commandAdvisory: CommandAdvisory? = nil
        /// What the screen did after the tap was sent. Nil with
        /// `--no-wait` and on physical iOS.
        public var settle: ActionObservation? = nil
        /// Whether the result that the caller named came. Nil when none
        /// was named.
        public var expect: ExpectationResult? = nil

        // Only present on an uncertain web tap. The daemon must pass this to
        // the client so it can report the failure with the observation.
        var addressBarOpened: Bool?

        public var actionFailure: ActionFailure? {
            guard addressBarOpened == true else { return ActionFailure(expect: expect, settle: settle) }
            return ActionFailure(
                message: "The tap was sent once. The address bar opened, so the result on the page is unknown.",
                hint: "Check the result before you tap again. If nothing happened, run `sim-use ui` to find the target again.",
                sent: true, settle: settle)
        }

        public init(x: Double, y: Double, kind: String? = nil, commandAdvisory: CommandAdvisory? = nil) {
            self.x = x
            self.y = y
            self.action = nil
            self.role = nil
            self.label = nil
            self.identifier = nil
            self.kind = kind
            self.commandAdvisory = commandAdvisory
        }

        /// Physical-iOS shape: the accessibility action sent and the
        /// element it resolved to, in the `ios-device tap` vocabulary.
        public init(action: String, role: String, label: String, identifier: String?) {
            self.x = nil
            self.y = nil
            self.action = action
            self.role = role
            self.label = label
            self.identifier = identifier
            self.kind = "physical"
        }

        /// Success line shared by every tap `format(_:)` site, so the
        /// coordinate and matched-element renderings cannot drift
        /// between the top-level forwarder and the namespaces. The
        /// element form matches `IOSDeviceCommand.Tap.summaryLine`
        /// byte-for-byte (pinned by test).
        public var summaryLine: String {
            if addressBarOpened == true { return "Tap sent once" }
            if let x, let y {
                return "✓ Tap at (\(x), \(y)) completed successfully"
            }
            let id = identifier.map { " #\($0)" } ?? ""
            return "Sent \(action ?? "Activate") to '\(label ?? "")' [\(role ?? "")]\(id)"
        }

        /// The success line, followed by what changed on the screen
        /// when the tap waited for it.
        public var outputText: String {
            ActionObservation.text(settle, expect: expect).map { summaryLine + "\n" + $0 } ?? summaryLine
        }

        private enum CodingKeys: String, CodingKey {
            case x
            case y
            case action
            case role
            case label
            case identifier
            case kind
            case settle
            case expect
            case addressBarOpened
        }
    }

    /// The rules themselves live on the shared groups
    /// (`TapTargetingOptions.validate(alias:)` /
    /// `TapTimingOptions.validate()`) so all three tap surfaces run the
    /// same table. ArgumentParser does not auto-validate nested option
    /// groups — the explicit calls here are load-bearing, and
    /// `TapValidationParityTests` pins that every surface makes them.
    public func validate() throws {
        try targeting.validate(alias: alias)
        try timing.validate()
        try TapTimingOptions.validateDuration(duration)
        try multiTouch.validate()
        try expect.validate(settle: settle)
    }

    public func execute() async throws -> ExecutionResult {
        try await Self.performTap(
            alias: alias,
            targeting: targeting,
            timing: timing,
            duration: duration,
            multiTouch: multiTouch,
            device: device,
            json: json,
            settle: settle,
            expectation: expect.expectation,
            deepRead: deepRead.mode,
            touch: .activation
        )
    }

    /// Typed executor entry point — the iOS mirror of
    /// `AndroidTapCommand.performTap`. Both `sim-use ios tap` (via
    /// `execute()` above) and the top-level `tap` / `long-press`
    /// forwarders call this directly with their parsed groups, so no
    /// backend command instance is ever hand-built and the
    /// wrapper-definition trap (#41/#42) cannot occur on this path.
    /// Callers are expected to have run the shared validators first.
    /// `deepRead` is nil when the caller did not name a mode.
    /// `expectation` needs a `settle` that waits (`ExpectOptions.validate`).
    public static func performTap(
        alias: String?,
        targeting: TapTargetingOptions,
        timing: TapTimingOptions,
        duration: Double?,
        multiTouch: MultiTouchOptions,
        device: DeviceOptions,
        json: JSONOutputOptions,
        settle: SettleOptions,
        expectation: ActionExpectation? = nil,
        deepRead: DeepReadMode?,
        touch: AccessibilityTargetResolver.TouchPolicy
    ) async throws -> ExecutionResult {
        let logger = SimUseLogger()
        // The caller's last read, before anything is sent.
        // An expected result needs the reads before and after the tap to be
        // of the same kind, so a mode that the caller names is for both.
        let watch = IOSSimActionSettle.begin(
            udid: device.resolved, options: settle, deepRead: expectation == nil ? nil : deepRead)
        let deepReadMode = deepRead ?? .ofLastRead(udid: device.resolved)
        let jsonOutput = json.enabled
        let frameFilter = Self.frameFilter(from: targeting)
        try await performEssentialSetup(logger: logger)
        try await performGlobalSetup(logger: logger)
        // Resizable app session (issue #143): touch HID cannot reach the
        // app, so refuse before resolving a target rather than report a
        // tap that was never delivered. `long-press` shares this path.
        try await RoutingDisplayGuard.assertTouchInputReachesApp(
            udid: device.resolved,
            verb: (duration ?? 0) > 0 ? "long-press" : "tap",
            logger: logger
        )

        let resolvedPoint: (x: Double, y: Double)
        let resolvedDescription: String
        let resolvedAdvisory: CommandAdvisory?
        // Non-nil for UI-space targets: their coordinates must be
        // transformed into framebuffer space before HID dispatch (issue
        // #34). Selectors and aliases are always UI space; explicit -x/-y
        // are too unless `--coordinate-space native` opts out.
        let calibration: OrientationCalibration?

        // Long-press uses the centre policy. Explicit expectations decide their own result.
        let checkToolbar = watch != nil && expectation == nil && touch == .activation
        var toolbar: SideToolbar?
        var delayed = false
        func delayIfRequested() async throws {
            guard !delayed else { return }
            delayed = true
            if let preDelay = timing.preDelay, preDelay > 0 {
                logger.info().log("Pre-delay: \(preDelay)s")
                try await HostWait.pause(for: .seconds(preDelay))
            }
        }

        // The screen that the expected result is compared with. It has to be
        // the one that gets the tap, so the delay is over before it is read,
        // and a selector takes the read that found its target.
        var before: WaitSnapshot?
        var screenProvider: AccessibilityPoller.ScreenProvider?
        if expectation != nil, let watch {
            try await delayIfRequested()
            var findsTargetLive = !targeting.hasExplicitCoordinates
            if let alias {
                if case .id = OutlineAliasResolver.parse(alias) { findsTargetLive = true } else { findsTargetLive = false }
            }
            if !findsTargetLive {
                before = try await watch.readBefore(logger: logger)
            } else {
                screenProvider = { _ in
                    let fetched = try await AccessibilityFetcher.fetchAccessibilityInfo(
                        for: device.resolved, logger: logger, includeRaw: false, deepRead: deepReadMode)
                    before = watch.snapshot(report: fetched.deepRead, outline: IOSSimDescribeUICommand.render(fetched, udid: device.resolved).outline)
                    return try AccessibilityPoller.ScreenRead(fetched)
                }
            }
        }

        if let alias {
            switch OutlineAliasResolver.parse(alias) {
            case .at, .list:
                do {
                    let (_, entry, payload) = try OutlineAliasResolver.resolveWithPayload(alias, udid: device.resolved)
                    // Do not let a user-supplied delay stale the live check.
                    try await delayIfRequested()
                    let (match, observation, innerControl) = try await verifiedTarget(
                        entry, cached: payload, touch: touch, inspectWebTarget: checkToolbar ? { toolbar = $0 } : nil
                    ) { point in
                        try await AccessibilityFetcher.fetchAccessibilityInfo(
                            for: payload.udid, point: point, logger: logger, includeRaw: false, deepRead: deepReadMode)
                    }
                    let point = touch == .activation ? (x: match.touchX, y: match.touchY) : (x: match.x, y: match.y)
                    if let check = observation.webCheck, !check.pids.isEmpty || match.role == "Link" {
                        let roots = try await AccessibilityFetcher.roots(of: observation)
                        let elements = roots.flatMap { $0.flattened() }.filter { $0.type == match.role && CoveredTarget.isSame($0, match) }
                        guard elements.count == 1, let element = elements.first else { throw WebTargetCheck.Failure() }
                        let verified = try await check.point(for: element)
                        resolvedPoint = (Double(verified?.x ?? CGFloat(point.x)), Double(verified?.y ?? CGFloat(point.y)))
                    } else {
                        resolvedPoint = (Double(point.x), Double(point.y))
                    }
                    resolvedDescription = "\(alias) (\(match.role) \"\(match.label)\") at (\(resolvedPoint.x), \(resolvedPoint.y))"
                    calibration = observation.calibration
                    resolvedAdvisory = CommandAdvisory.merged([
                        observation.advisory,
                        innerControl,
                        calibration?.advisory,
                        calibration.flatMap { staleSnapshotAdvisory(calibration: $0, payload: payload) },
                    ].compactMap { $0 })
                } catch {
                    if !jsonOutput {
                        print("Warning: \(error.localizedDescription) No tap performed.", to: &standardError)
                    }
                    throw error
                }
            case .id(let uniqueId):
                // `#<id>` delegates to the live-AX `--id` path so it
                // benefits from the same wait-timeout / ambiguity
                // handling. No alias cache read — the selector is
                // self-contained and works across multiple snapshots.
                do {
                    let hidTarget = try await AccessibilityPoller.resolveWithPollingHIDTarget(
                        query: .id(uniqueId),
                        simulatorUDID: device.resolved,
                        waitTimeout: timing.waitTimeout,
                        pollInterval: timing.pollInterval,
                        elementType: targeting.elementType,
                        frameFilter: frameFilter,
                        screenProvider: screenProvider,
                        deepRead: deepReadMode,
                        touch: touch,
                        logger: logger
                    )
                    resolvedPoint = hidTarget.ui
                    resolvedAdvisory = hidTarget.advisory
                    if checkToolbar { toolbar = hidTarget.target.sideToolbar }
                    calibration = hidTarget.calibration
                    resolvedDescription = "#\(uniqueId) (AXUniqueId) at (\(resolvedPoint.x), \(resolvedPoint.y))"
                } catch let error as ElementResolutionError {
                    if !jsonOutput {
                        print("Warning: \(error.localizedDescription) No tap performed.", to: &standardError)
                    }
                    throw error
                }
            case nil:
                throw CLIError(errorDescription: "Internal error: alias '\(alias)' passed validation but could not be parsed.")
            }
        } else if let explicit = try TapCoordinateResolver.resolve(x: targeting.pointX, y: targeting.pointY, point: targeting.point) {
            resolvedPoint = (x: explicit.x, y: explicit.y)
            resolvedDescription = "(\(explicit.x), \(explicit.y))"
            if targeting.effectiveCoordinateSpace == .ui {
                let uiCalibration = await UISpaceCalibrationLoader.load(
                    udid: device.resolved,
                    fallbackMessage: UISpaceCalibrationLoader.explicitCoordinatesFallback,
                    logger: logger
                )
                resolvedAdvisory = uiCalibration.advisory
                calibration = uiCalibration
            } else {
                resolvedAdvisory = nil
                calibration = nil
            }
        } else {
            let query: AccessibilityQuery
            if let elementID = targeting.elementID {
                query = .id(elementID)
            } else if let elementLabel = targeting.elementLabel {
                query = .label(elementLabel)
            } else if let elementValue = targeting.elementValue {
                query = .value(elementValue)
            } else if let labelContains = targeting.labelContains {
                query = .labelContains(labelContains)
            } else if let labelRegex = targeting.labelRegex {
                query = .labelRegex(pattern: labelRegex)
            } else {
                throw CLIError(errorDescription: "Unexpected state: no coordinates and no element query.")
            }

            do {
                let hidTarget = try await AccessibilityPoller.resolveWithPollingHIDTarget(
                    query: query,
                    simulatorUDID: device.resolved,
                    waitTimeout: timing.waitTimeout,
                    pollInterval: timing.pollInterval,
                    elementType: targeting.elementType,
                    frameFilter: frameFilter,
                    screenProvider: screenProvider,
                    deepRead: deepReadMode,
                    touch: touch,
                    logger: logger
                )
                resolvedPoint = hidTarget.ui
                resolvedAdvisory = hidTarget.advisory
                if checkToolbar { toolbar = hidTarget.target.sideToolbar }
                calibration = hidTarget.calibration
            } catch let error as ElementResolutionError {
                if !jsonOutput {
                    print("Warning: \(error.localizedDescription) No tap performed.", to: &standardError)
                }
                throw error
            }

            resolvedDescription = "matched element at (\(resolvedPoint.x), \(resolvedPoint.y))"
        }

        // Second look at the session gate, now that selector resolution
        // has fetched a tree: a scene-sized root lets the fetcher bypass a
        // cached "no session" (issue #143), so a session that started
        // inside the cache window is known by now. Cache hit otherwise —
        // effectively free. Raw -x/-y fetched nothing and relies on the
        // first check alone.
        try await RoutingDisplayGuard.assertTouchInputReachesApp(
            udid: device.resolved,
            verb: (duration ?? 0) > 0 ? "long-press" : "tap",
            logger: logger
        )

        // UI space → framebuffer space for HID; identity (and -x/-y) pass
        // through untouched. Logging and ExecutionResult keep UI-space
        // coordinates so output matches the outline the user is reading.
        let dispatchPoint = calibration?.hidPoint(x: resolvedPoint.x, y: resolvedPoint.y) ?? resolvedPoint

        logger.info().log("Tapping at \(resolvedDescription)")
        if dispatchPoint != resolvedPoint, let calibration {
            logger.info().log("Orientation \(calibration.orientation.rawValue): dispatching HID at (\(dispatchPoint.x), \(dispatchPoint.y))")
        }

        try await delayIfRequested()

        // Throws when the screen cannot show the result: nothing is sent.
        let expecting = try before.flatMap { before in try expectation?.begin(before: before) }

        if multiTouch.fingers == 2 {
            // Finger geometry is defined in UI space (offsets relative to
            // what the user sees); both fingers cross into framebuffer
            // space together.
            let finger2UI = multiTouch.fingerTwoPoint(forFinger1: resolvedPoint)
            let finger2 = calibration?.hidPoint(x: finger2UI.x, y: finger2UI.y) ?? finger2UI
            logger.info().log("Two-finger tap: finger1=(\(resolvedPoint.x),\(resolvedPoint.y)) finger2=(\(finger2UI.x),\(finger2UI.y)) duration=\(duration ?? 0)s")
            // The Down+Up shape with no Move events still registers as
            // a continuous gesture (the recogniser keys on finger
            // identifier continuity, not event count). When a duration
            // is supplied we hold via sleep between Down and Up so
            // UILongPressGestureRecognizer observes the hold; for the
            // instantaneous tap path we still send one Move so iOS
            // sees a complete (Down → Move → Up) stream.
            let session = try await HIDInteractor.makeSession(for: device.resolved, logger: logger)
            let hold = duration ?? 0
            // Empirical: sending Down → Move → Up with no gap between
            // events makes SimulatorKit's `IndigoHIDMessageForMouseNSEvent`
            // return nil for the second message — likely an internal
            // state-machine constraint. The MultiTouchDispatcher sleeps
            // twice per call (Down→Move, Move→Up), so a `--duration D`
            // hold needs stepMs = D*500 to land at a wall-clock of D
            // seconds. Without the halving the hold would be ~2×D.
            // For the instantaneous tap path (no duration), keep the
            // 30 ms breathing-room minimum on each gap.
            let minStepMs = 30
            let stepMs = hold > 0 ? max(minStepMs, Int((hold * 500).rounded())) : minStepMs
            try await MultiTouchDispatcher.run(
                session: session,
                start: (p1: dispatchPoint, p2: finger2),
                end: (p1: dispatchPoint, p2: finger2),
                steps: 1,
                stepMs: stepMs,
                logger: logger
            )
        } else if case .held(let hold) = Self.dispatch(for: duration) {
            // The default hold is a delay inside one HID event. Two events
            // with a sleep between them can lose the first one when the
            // transport has to connect again, after a reboot for example.
            try await HIDInteractor.performHIDEvent(
                SimulatorHIDEvent.tapAt(x: dispatchPoint.x, y: dispatchPoint.y, duration: hold),
                for: device.resolved,
                logger: logger
            )
        } else if case .split(let duration) = Self.dispatch(for: duration) {
            // Split the tap into down → sleep → up so iOS gesture
            // recognisers (notably UISwitch) observe a real hold. A
            // combined `.tapAt` event submits down and up effectively
            // simultaneously and is ignored by some recognisers.
            // A new connection cannot release the original contact after an interruption.
            let session = try await HIDInteractor.makeSession(for: device.resolved, logger: logger)
            logger.info().log("Touch down (hold \(duration)s)")
            try await HIDInteractor.performHIDEvent(
                SimulatorHIDEvent.touch(direction: .down, x: dispatchPoint.x, y: dispatchPoint.y),
                in: session,
                logger: logger
            )
            try await HostWait.pause(for: .seconds(duration))
            logger.info().log("Touch up")
            try await HIDInteractor.performHIDEvent(
                SimulatorHIDEvent.touch(direction: .up, x: dispatchPoint.x, y: dispatchPoint.y),
                in: session,
                logger: logger
            )
        } else {
            try await HIDInteractor.performHIDEvent(
                SimulatorHIDEvent.tapAt(x: dispatchPoint.x, y: dispatchPoint.y),
                for: device.resolved,
                logger: logger
            )
        }

        if let postDelay = timing.postDelay, postDelay > 0 {
            logger.info().log("Post-delay: \(postDelay)s")
            try await HostWait.pause(for: .seconds(postDelay))
        }

        logger.info().log("Tap sent")
        var result = ExecutionResult(x: resolvedPoint.x, y: resolvedPoint.y, commandAdvisory: resolvedAdvisory)
        var inspectLastRead: (([AccessibilityElement], DisplayOrientation?) -> Void)?
        if let toolbar {
            inspectLastRead = { tree, orientation in
                if orientation == calibration?.orientation, toolbar.expanded(in: tree) {
                    result.addressBarOpened = true
                }
            }
        }
        let observation = await watch?.observe(expecting: expecting, logger: logger, inspectLastRead: inspectLastRead)
        result.settle = observation
        result.expect = observation.flatMap { expecting?.result($0) }
        return result
    }

    /// The hold of a tap that names none. A finger is never down for no time:
    /// with a combined down and up event a UISwitch turned in 4 of 28 taps,
    /// and with a hold of 10 ms or more in 110 of 111.
    static let defaultHold = 0.03

    /// How a single-finger tap is sent.
    enum Dispatch: Equatable {
        /// One HID event with down and up at the same moment: `--duration 0`.
        case combined
        /// One HID event with a delay between down and up: no `--duration`.
        case held(Double)
        /// Down, a sleep of the host, up: a positive `--duration`.
        case split(Double)
    }

    static func dispatch(for duration: Double?) -> Dispatch {
        guard let duration else { return .held(defaultHold) }
        return duration > 0 ? .split(duration) : .combined
    }

    /// `read` gives the element at a point, or the whole screen for nil.
    static func verifiedTarget(
        _ entry: OutlineCache.Payload.Entry, cached: OutlineCache.Payload, touch: AccessibilityTargetResolver.TouchPolicy,
        inspectWebTarget: ((SideToolbar?) -> Void)? = nil,
        read: (AccessibilityPoint?) async throws -> AccessibilityFetcher.FetchResult
    ) async throws -> (OutlineCache.Payload.Entry, AccessibilityFetcher.FetchResult, CommandAdvisory?) {
        let verification = AliasVerification(target: entry, cached: cached, touchesActivationPoint: touch == .activation)
        func observe(
            _ point: AccessibilityPoint?
        ) async throws -> (OutlineCache.Payload, AccessibilityFetcher.FetchResult, tree: [AccessibilityElement]) {
            let result = try await read(point)
            var tree: [AccessibilityElement] = []
            let (outline, app, pid) = IOSSimDescribeUICommand.render(result, udid: cached.udid) { tree = $0 }
            let snapshot = OutlineCache.makePayload(outline: outline, udid: cached.udid, appPackage: app, processID: pid)
            return (snapshot, result, tree)
        }

        // A point query can miss entirely after a move. Only the full
        // observation may authorize following a target to another position.
        // With a deep read, because only that one can find a second element
        // with the same name.
        // A probe has no root element, so it cannot tell where the screen ends.
        func isOnScreen(_ size: OutlineCache.Payload.Size) -> Bool {
            (try? OffScreenTargetError.check(entry, point: (entry.x, entry.y), screen: size)) != nil
        }
        var hit: AccessibilityElement?
        if verification.shouldProbe, isOnScreen(cached.screen),
           let (snapshot, result, tree) = try? await observe(AccessibilityPoint(x: Double(entry.x), y: Double(entry.y))) {
            let size = result.calibration?.uiScreenSize().map {
                OutlineCache.Payload.Size(width: Int($0.width.rounded()), height: Int($0.height.rounded()))
            }
            // Keep the coverage check. A hit on the page alone cannot tell
            // whether the address bar is already open.
            let web = tree.flatMap { $0.flattened() }.filter { $0.traits?.contains("WebContent") == true }
            let needsCheck = web.contains { node in
                if let pid = node.pid {
                    if result.webCheck?.pids.contains(pid) == true { return true }
                    if result.zoomedWeb.contains(pid) { return false }
                }
                guard let frame = node.frame else { return false }
                return WebLinkPlacement.needsCheck(isLink: node.type == "Link", width: frame.width, height: frame.height)
            }
            if !needsCheck, verification.matchesPoint(snapshot), size.map(isOnScreen) ?? true,
               inspectWebTarget == nil || tree.first?.traits?.contains("WebContent") != true || !SideToolbar.possible(in: cached) {
                return (entry, result, nil)
            }
            hit = tree.first
        }
        let live: OutlineCache.Payload
        let result: AccessibilityFetcher.FetchResult
        let tree: [AccessibilityElement]
        do {
            (live, result, tree) = try await observe(nil)
        } catch {
            throw AliasVerification.Failure("live read failed: \(error.localizedDescription)")
        }
        // Such a read has only the normal tree, so a second element with the same name can be missing.
        guard result.deepRead?.outcome != .screenChanged else {
            throw AliasVerification.Failure("the screen changed during the live read")
        }
        let match = try verification.resolve(in: live)
        let point = touch == .activation ? (match.touchX, match.touchY) : (match.x, match.y)
        try OffScreenTargetError.check(match, point: point, screen: live.screen)
        if let inspectWebTarget, tree.flatMap({ $0.flattened() }).contains(where: { element in
            element.traits?.contains("WebContent") == true && element.type == match.role && CoveredTarget.isSame(element, match)
        }) {
            inspectWebTarget(SideToolbar(in: tree))
        }
        // The probe said who is at the old centre. That is about this tap only
        // when it goes to the same point.
        guard point == (entry.x, entry.y) else { return (match, result, nil) }
        return (match, result, try CoveredTarget.check(match, hit: hit, in: tree))
    }

    public func format(_ result: ExecutionResult) -> CommandOutput {
        .line(result.outputText)
    }

    /// The `@N` cache was written by a `describe-ui` run whose screen
    /// size no longer matches the calibrated orientation's UI size —
    /// either the device rotated since the snapshot or the foreground
    /// screen changed shape. The tap still proceeds best-effort (the
    /// transform is correct for coordinates that are still valid), but
    /// the caller should know why it might have missed.
    static func staleSnapshotAdvisory(
        calibration: OrientationCalibration,
        payload: OutlineCache.Payload
    ) -> CommandAdvisory? {
        guard let size = calibration.uiScreenSize() else { return nil }
        guard abs(size.width - Double(payload.screen.width)) > 1
            || abs(size.height - Double(payload.screen.height)) > 1
        else { return nil }
        return CommandAdvisory(
            kind: .orientationCalibrationFallback,
            message: "Snapshot was captured at \(payload.screen.width)x\(payload.screen.height) but the current \(calibration.orientation.rawValue) screen is \(Int(size.width))x\(Int(size.height)) — the device rotated or the screen changed since describe-ui; target rechecked against the live UI. Re-run describe-ui for current numbering."
        )
    }
}
