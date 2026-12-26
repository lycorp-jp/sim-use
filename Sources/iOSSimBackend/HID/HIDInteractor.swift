// SPDX-License-Identifier: Apache-2.0
import Foundation
import FBControlCore
import FBSimulatorControl
import SimUseCore

// MARK: - HID Interactor
@MainActor
public struct HIDInteractor {

    /// A HID session against one simulator boot. Commands that hold a
    /// Session across many events (type, batch, gesture) do not re-check
    /// boot identity per event: a mid-burst reboot fails the burst —
    /// loudly, via the send deadline — and the next command recovers
    /// through the boot gate in `getOrCreateHIDConnection`.
    public struct Session {
        public let simulatorUDID: String
        let connection: CachedConnection
        public var simulator: Simulator { connection.owner }
        public var hid: SimulatorHID { connection.hid }
        public var transport: SimulatorHIDTransportType { hid.inputTransport }
    }

    // Cache for HID connections per simulator. Each entry carries the
    // boot token it was created against (see HIDBootIdentity): the
    // connection's mach port dies with that boot, and a send through a
    // dead port hangs or silently drops input (issue #55), so reuse
    // must be gated on the token before anything is sent.
    struct CachedConnection {
        // The transport can hold a weak simulator reference. A later lookup
        // of the same UDID can return a different instance.
        let owner: Simulator
        let input: SimulatorHIDSession
        let bootToken: HIDBootToken
        var hid: SimulatorHID { input.hid }

        func disconnect() {
            // A timed-out send may still own idb's operation lease. Never
            // make the caller wait for the drain behind that send.
            Task { [self] in
                await input.close()
                withExtendedLifetime(owner) {}
            }
        }
    }

    private static var hidConnections: [String: CachedConnection] = [:]

    /// Configurable stabilization delay to ensure HID events are fully processed
    /// Can be set via SIM_USE_HID_STABILIZATION_MS environment variable
    private static var stabilizationDelayMs: UInt64 {
        if let envValue = ProcessInfo.processInfo.environment["SIM_USE_HID_STABILIZATION_MS"],
           let milliseconds = UInt64(envValue) {
            return min(milliseconds, 1000)
        }
        return 25
    }

    /// If CoreSimulator cannot identify itself, idb assumes Indigo. Do not
    /// let a missing version silently select a transport that can drop input.
    nonisolated static func requestedTransport(_ override: String?, version: String?) throws -> SimulatorHIDTransportType? {
        guard let version, !version.isEmpty,
              version.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ UInt($0) != nil }) else {
            throw CLIError(errorDescription: "Cannot determine the loaded CoreSimulator version. Check the Xcode installation before sending input.")
        }
        switch override?.lowercased() {
        case nil, "": return nil
        case "indigo": return .indigo
        case "dtuhid": return .dtuhid
        default: throw CLIError(errorDescription: "Unknown SIM_USE_HID_TRANSPORT. Use indigo or dtuhid, or unset it for automatic selection.")
        }
    }

    /// Deadline for a single HID send (see HIDSendDeadline). A single
    /// perform can legitimately run ~10 s (swipe/press durations), so
    /// the default leaves generous headroom. Override via
    /// SIM_USE_HID_SEND_TIMEOUT_MS; 0 disables the deadline.
    private static var sendTimeoutMs: UInt64 {
        if let envValue = ProcessInfo.processInfo.environment["SIM_USE_HID_SEND_TIMEOUT_MS"],
           let milliseconds = UInt64(envValue) {
            return milliseconds
        }
        return 30_000
    }

    public static func makeSession(for simulatorUDID: String, logger: SimUseLogger) async throws -> Session {
        logger.info().log("Loading private frameworks for HID operations...")
        let frameworkLoader = SimulatorControlFrameworkLoader.xcodeFrameworks
        // Xcode 27 removed SimulatorKit; surface an actionable message
        // (select Xcode 26.x) before the loader fails cryptically.
        try XcodeCompatibility.assertSimulatorKitAvailable(logger: logger)
        do {
            try frameworkLoader.loadPrivateFrameworks(logger)
            logger.info().log("Private frameworks loaded successfully.")
        } catch {
            logger.error().log("Failed to load private frameworks: \(error)")
            throw CLIError(errorDescription: "SimulatorKit is required for HID interactions. Error: \(error)")
        }

        let simulatorSet = try await getSimulatorSet(deviceSetPath: nil, logger: logger)
        logger.info().log("FBSimulatorSet obtained.")

        guard let simulator = simulatorSet.allSimulators.first(where: { $0.udid == simulatorUDID }) else {
            throw CLIError(errorDescription: "Simulator with UDID \(simulatorUDID) not found in set.")
        }

        logger.info().log("Target (FBSimulator) obtained: \(simulator.udid)")
        logger.info().log("Simulator name: \(simulator.name)")

        guard simulator.state == .booted else {
            throw CLIError(errorDescription: "Simulator with UDID \(simulatorUDID) is not booted. Current state: \(simulator.state)")
        }
        logger.info().log("Simulator state verified: booted")

        let cached = try await getOrCreateHIDConnection(for: simulator, logger: logger)
        return Session(simulatorUDID: simulatorUDID, connection: cached)
    }

    public static func performHIDEvent(_ event: SimulatorHIDEvent, in session: Session, logger: SimUseLogger) async throws {
        try await HIDPerformRecovery.perform(interrupted: { session.hid.inputInterrupted }) {
            try await performHIDEventOnce(event, in: session, logger: logger)
        } invalidate: {
            logger.error().log("Dropping failed HID connection for \(session.simulatorUDID)")
            clearHIDConnection(for: session.simulatorUDID)
        }
        logger.info().log("HID event performed successfully.")
    }

    nonisolated static func checkTouchTransport(_ transport: SimulatorHIDTransportType, requiresDTUHID: Bool) throws {
        guard !requiresDTUHID || transport == .dtuhid else {
            throw CLIError(errorDescription: "This display requires DTUHID. Check that CoreSimulator supports DTUHID and unset SIM_USE_HID_TRANSPORT before sending input.")
        }
    }

    private static func performHIDEventOnce(_ event: SimulatorHIDEvent, in session: Session, logger: SimUseLogger) async throws {
        logger.info().log("Performing HID event...")
        let route = try await routeTouches(of: event, in: session)
        event.countOperations()
        let timeoutMs = sendTimeoutMs
        // Capture the Sendable handle, not the simulator that owns it.
        let hid = session.hid
        if timeoutMs > 0 {
            let udid = session.simulatorUDID
            try await HIDSendDeadline.run(milliseconds: timeoutMs) {
                try await hid.send(event: event, logger: logger, nativePanel: route?.panel ?? .main)
            } onTimeout: {
                CLIError(errorDescription: """
                HID event delivery timed out after \(timeoutMs) ms; the connection to \
                simulator \(udid) may be dead (rebooted mid-command?). The cached \
                connection is dropped and rebuilt on the next command. Some input may \
                have reached the app. Check `sim-use ui --device \(udid)` before sending \
                more input. Do not repeat the action if the result is unclear.
                """)
            }
        } else {
            try await hid.send(event: event, logger: logger, nativePanel: route?.panel ?? .main)
        }
        if stabilizationDelayMs > 0 {
            logger.info().log("Applying stabilization delay of \(stabilizationDelayMs)ms...")
            try await HostWait.pause(for: .milliseconds(stabilizationDelayMs))
        }
    }

    /// Key events are those of a hardware keyboard. While the simulator
    /// shows its software keyboard (hardware keyboard not connected), iOS
    /// still takes the letters but treats Shift as the on-screen Shift
    /// key: `Hello World` arrives as `hello World`, `HELLO WORLD` or
    /// `hello world`, and Shift+key combos lose the modifier. So a command
    /// about to send modified keys calls this first: when the software
    /// keyboard is shown, it connects the hardware keyboard, as Simulator's
    /// I/O > Keyboard > Connect Hardware Keyboard does, and gives the software
    /// keyboard a second to leave. Keys sent while the switch is
    /// in progress are still read the old way. The keyboard stays
    /// connected afterwards: switching back is what leaves Shift ignored
    /// for good.
    ///
    /// The session has already negotiated its transport. Check for cancellation
    /// before making a persistent change to the keyboard setting. Everything
    /// after that is best effort: a failure is logged and the keys are sent.
    public static func connectHardwareKeyboardIfSoftwareKeyboardShown(in session: Session, logger: SimUseLogger) async throws {
        let udid = session.simulatorUDID
        try await connectHardwareKeyboard(
            udid: udid,
            logger: logger,
            checkDelivery: { try Task.checkCancellation() },
            softwareKeyboardShown: { try await SoftKeyboardDetector.detect(for: udid, logger: logger).visible },
            connect: { try session.simulator.device.setHardwareKeyboardEnabled(true, keyboardType: 0) },
            pause: { try await HostWait.poll(for: $0) }
        )
    }

    /// The steps of `connectHardwareKeyboardIfSoftwareKeyboardShown`, with
    /// the device behind closures so the order can be tested.
    static func connectHardwareKeyboard(
        udid: String,
        logger: SimUseLogger,
        now: () -> ContinuousClock.Instant = { .now },
        checkDelivery: () async throws -> Void,
        softwareKeyboardShown: () async throws -> Bool,
        connect: () throws -> Void,
        pause: (Duration) async throws -> Void
    ) async throws {
        try await checkDelivery()
        do {
            guard try await softwareKeyboardShown() else { return }
            logger.info().log("Software keyboard shown; connecting the hardware keyboard of \(udid) so modifier keys apply")
            try connect()
            // On some simulators the full keyboard stays up until the first
            // key arrives. Charge accessibility reads to the same budget as pauses.
            let deadline = now().advanced(by: .seconds(1))
            while true {
                let remaining = now().duration(to: deadline)
                guard remaining > .zero else { break }
                try await pause(min(remaining, .milliseconds(100)))
                guard now() < deadline else { break }
                if try await !softwareKeyboardShown() { return }
            }
            logger.error().log("The software keyboard of \(udid) is still shown after connecting the hardware keyboard. Shifted characters may be typed wrong.")
        } catch {
            logger.error().log("Could not connect the hardware keyboard of \(udid): \(error.localizedDescription). Shifted characters may be typed wrong while the software keyboard is shown.")
        }
    }

    /// Points the connection's touch input at the display that hosts the
    /// app (an unfolded iPhone Duo's inner display, a Resize Mode session),
    /// or back at the main display. Resolved per event from the daemon's
    /// cached routing state; keyboard and button events are device-wide
    /// and skip it. Work record: docs/ai/010-display-routing/000-plan.md.
    static func routeTouches(of event: SimulatorHIDEvent, in session: Session) async throws -> TouchRoute? {
        guard event.containsTouch else { return nil }
        let udid = session.simulatorUDID
        let route = try await RoutingDisplayResolver.current(udid: udid).hidRoute()
        let multiDisplay = await SimulatorDisplayTopologyMonitor.shared.state(for: udid).topology?.isMultiDisplay ?? false
        try checkTouchTransport(session.transport, requiresDTUHID: touchRequiresDTUHID(route: route, multiDisplay: multiDisplay))
        return route
    }

    /// Whether only DTUHID delivers touch input: a route to a digitizer
    /// other than the main display's, or any display of a multi-display
    /// simulator. Indigo touch input on the iPhone Duo cover reports
    /// success and is lost (docs/ai/010-display-routing/007-duo-cover-indigo-touch.md).
    nonisolated static func touchRequiresDTUHID(route: TouchRoute?, multiDisplay: Bool) -> Bool {
        route != nil || multiDisplay
    }

    public static func performHIDEvent(_ event: SimulatorHIDEvent, for simulatorUDID: String, logger: SimUseLogger) async throws {
        let session = try await makeSession(for: simulatorUDID, logger: logger)
        try await performHIDEvent(event, in: session, logger: logger)
    }

    private static func getOrCreateHIDConnection(for simulator: Simulator, logger: SimUseLogger) async throws -> CachedConnection {
        let currentToken = HIDBootIdentity.token(dataDirectory: simulator.device.dataPath(), udid: simulator.udid)
        if let cached = hidConnections[simulator.udid] {
            if !cached.hid.inputInterrupted, HIDBootIdentity.isReusable(cachedToken: cached.bootToken, currentToken: currentToken) {
                logger.info().log("Using existing HID connection for simulator \(simulator.udid)")
                return cached
            }
            logger.info().log("HID session expired for simulator \(simulator.udid); discarding cached HID connection")
            cached.disconnect()
            hidConnections.removeValue(forKey: simulator.udid)
        }

        // A registered dtuhidd service can be idle until the first connection.
        // idb selects by the loaded CoreSimulator and verifies a live peer.
        // A failed handshake must not cache anything or try a second transport.
        let version = NSClassFromString("SimDevice").flatMap { Bundle(for: $0).infoDictionary?["CFBundleVersion"] as? String }
        let requested = try requestedTransport(ProcessInfo.processInfo.environment["SIM_USE_HID_TRANSPORT"], version: version)
        let input = try await SimulatorHIDSession.open(simulator, transport: requested)
        logger.info().log("HID transport: \(input.hid.inputTransport) (CoreSimulator \(version ?? "unknown"))")
        let connection = CachedConnection(owner: simulator, input: input, bootToken: currentToken)
        hidConnections[simulator.udid] = connection
        return connection
    }

    public static func clearHIDConnections() {
        for cached in hidConnections.values {
            cached.disconnect()
        }
        hidConnections.removeAll()
    }

    /// Drop the cached HID connection for a single UDID. Used by
    /// daemon stale-simulator detection (LINEIOS-216942): once the
    /// daemon proves the simulator was shut down out of band, the
    /// cached `SimulatorHID` handle is dead and must not be reused
    /// even if the same UDID is re-booted before the daemon process
    /// itself terminates.
    public static func clearHIDConnection(for simulatorUDID: String) {
        hidConnections[simulatorUDID]?.disconnect()
        hidConnections.removeValue(forKey: simulatorUDID)
    }
}

extension SimulatorHIDEvent {
    /// Adds this event to the counts of the running command. The keys of a
    /// composite count one by one, so that sending them together changes the
    /// deliveries and not the events.
    func countOperations() {
        OperationStats.count { counts in
            counts.inputSends += 1
            count(into: &counts)
        }
    }

    private func count(into counts: inout OperationStats.Counts) {
        switch self {
        case .composite(let events): events.forEach { $0.count(into: &counts) }
        case .delay(let seconds): counts.waitMs += seconds * 1000
        default: counts.inputEvents += 1
        }
    }

    /// True for a touch, a two-finger touch, or a composite holding one.
    var containsTouch: Bool {
        switch self {
        case .touch, .twoFingerTouch:
            return true
        case .composite(let events):
            return events.contains { $0.containsTouch }
        default:
            return false
        }
    }
}

private extension TouchRoute {
    var panel: SimulatorHID.NativePanel {
        .display(target: digitizerTarget, pixels: screenSize, scale: screenScale)
    }
}
