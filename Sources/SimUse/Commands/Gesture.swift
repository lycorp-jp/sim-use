// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore
import AndroidBackend
import DeviceInputProtocol
import iOSDeviceBackend
import iOSSimBackend

/// Top-level cross-platform `gesture` verb. Owns the flag surface
/// and resolves the target platform, then delegates to the per-backend
/// command (`IOSSimGestureCommand` for iOS Simulator UDIDs,
/// `AndroidGestureCommand.performGesture` for adb serials).
///
/// `--delta` is iOS-HID-specific and silently ignored on Android
/// (dispatchGesture interpolates the stroke internally).
struct Gesture: SimUseExecutableCommand {
    typealias ExecutionResult = IOSSimGestureCommand.ExecutionResult

    static let configuration = CommandConfiguration(
        abstract: "Perform preset gesture patterns.",
        discussion: """
        Execute common gesture patterns without specifying coordinates.

        Single-finger presets:
          scroll-up, scroll-down, scroll-left, scroll-right
          swipe-from-left-edge, swipe-from-right-edge
          swipe-from-top-edge, swipe-from-bottom-edge

        Two-finger presets (use --scale / --angle / --center-x /
        --center-y / --radius to control geometry; --delta is ignored):
          pinch-in, pinch-out, rotate-cw, rotate-ccw

        Examples:
          sim-use gesture swipe-from-left-edge --screen-width 430 --screen-height 932 --udid SIMULATOR_UDID
          sim-use gesture pinch-out --scale 2.5 --radius 100 --udid SIMULATOR_UDID
          sim-use gesture rotate-cw --angle 45 --udid SIMULATOR_UDID

        Platforms:
          * iOS — single-finger presets are orientation-aware: their math runs
            in the current visual space (auto-detected size and rotation), so
            scroll-up scrolls content up on a rotated device too. Pinch/rotate
            presets remain device-native portrait space (390×844 default).
            HID granularity is controlled by --delta (single-finger) or
            --steps / --step-ms (multi-touch).
          * Physical iPhone or iPad — all presets use the points of the screen in
            its present orientation, as `ui` prints them. The single-finger and
            pinch presets work. rotate-*, --steps, --step-ms and
            --coordinate-space native are refused.
          * Android — coordinates default to the device's real display in pixels
            (auto-detected via the bridge). --delta, --steps, --step-ms are
            iOS-HID-specific and silently ignored on Android, since
            dispatchGesture interpolates the stroke internally.
        """
    )

    @Argument(help: "Gesture preset. The four scroll-* presets are deprecated. Use sim-use scroll in the opposite direction.")
    var preset: GesturePreset

    @Option(name: .customLong("screen-width"), help: "Canvas width for the preset math. iOS single-finger presets: visual space, auto-detected by default (390 fallback); iOS pinch/rotate presets: the same visual canvas by default, device-native portrait with a fixed 390 default under --coordinate-space native. Android: real display pixels, auto-detected for all presets.")
    var screenWidth: Double?

    @Option(name: .customLong("screen-height"), help: "Canvas height for the preset math. iOS single-finger presets: visual space, auto-detected by default (844 fallback); iOS pinch/rotate presets: the same visual canvas by default, device-native portrait with a fixed 844 default under --coordinate-space native. Android: real display pixels, auto-detected for all presets.")
    var screenHeight: Double?

    @Option(name: .customLong("duration"), help: "Duration of the gesture in seconds. Defaults to the preset baseline (0.3s edge / 0.5s scroll+pinch+rotate), except rotate presets auto-extend to |angle|/180s for sweeps > 90° so angular velocity stays near 180°/sec (recogniser sweet spot). Pass explicitly to override.")
    var duration: Double?

    @Option(name: .customLong("delta"), help: "Distance between touch points in pixels for single-finger presets (uses preset default if not specified). Ignored for pinch / rotate presets.")
    var delta: Double?

    @Option(name: .customLong("scale"), help: "Pinch scale ratio (end radius / start radius). Defaults: 2.0 for pinch-out, 0.5 for pinch-in. Ignored for non-pinch presets.")
    var scale: Double?

    @Option(name: .customLong("angle"), help: "Rotation sweep in degrees for rotate-cw / rotate-ccw. Default 90.0. Ignored for non-rotate presets.")
    var angle: Double?

    @Option(name: .customLong("center-x"), help: "Pivot X for pinch / rotate presets (pixels). Defaults to screen center.")
    var centerX: Double?

    @Option(name: .customLong("center-y"), help: "Pivot Y for pinch / rotate presets (pixels). Defaults to screen center.")
    var centerY: Double?

    @Option(name: .customLong("radius"), help: "Start radius for pinch / rotate presets (pixels). Default 80.")
    var radius: Double?

    @Option(name: .customLong("steps"), help: "Number of interpolated HID Move events between Down and Up for multi-touch presets (iOS only). Default 10.")
    var steps: Int = 10

    @Option(name: .customLong("step-ms"), help: "Sleep between Move events in milliseconds for multi-touch presets (iOS only). Derived from --duration / --steps when omitted.")
    var stepMs: Int?

    @Option(name: .customLong("pre-delay"), help: "Delay before starting the gesture in seconds.")
    var preDelay: Double?

    @Option(name: .customLong("coordinate-space"), help: "Pinch / rotate presets only. iOS: the space of --center-x/--center-y, --radius and the canvas — 'ui' (the default; visual space as printed by describe-ui, orientation-calibrated) or 'native' (the device's native portrait points, legacy 390x844 canvas). Android coordinates are always display space — the flag is accepted and ignored there. Directional presets reject it.")
    var coordinateSpace: CoordinateSpace?

    @Option(name: .customLong("post-delay"), help: "Delay after completing the gesture in seconds.")
    var postDelay: Double?

    @OptionGroup var device: DeviceOptions

    @OptionGroup var settle: SettleOptions

    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }

    func clientPreflight() async { preset.warnIfDeprecated() }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    var simulatorUDIDForDaemon: String? { device.resolved }

    func format(_ result: ExecutionResult) -> CommandOutput { CommandOutput.empty.adding(result.settle) }

    func validate() throws {
        try IOSSimGestureCommand.validateOptions(
            preset: preset,
            screenWidth: screenWidth,
            screenHeight: screenHeight,
            duration: duration,
            delta: delta,
            scale: scale,
            angle: angle,
            centerX: centerX,
            centerY: centerY,
            radius: radius,
            steps: steps,
            stepMs: stepMs,
            preDelay: preDelay,
            postDelay: postDelay,
            coordinateSpace: coordinateSpace
        )
    }

    func execute() async throws -> ExecutionResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try await executeAndroid()
        case .iOSDevice:
            return try await executeIOSDevice()
        case .iOSSim, .none:
            return try await executeIOSSim()
        }
    }

    private func executeIOSDevice() async throws -> ExecutionResult {
        if let rejection = physicalFormRejection() { throw rejection }
        let watch = PhysicalActionSettle.begin(udid: device.resolved, options: settle)
        if let preDelay, preDelay > 0 {
            try await HostWait.pause(for: .seconds(preDelay))
        }
        let size = if let screenWidth, let screenHeight {
            (width: screenWidth, height: screenHeight)
        } else {
            try await DeviceScreenReader.beforeTouch { try await DeviceScreenReader.screenSize(of: device.resolved) }
        }
        let advisory = try await IOSDeviceInput.send(
            physicalInput(width: screenWidth ?? size.width, height: screenHeight ?? size.height), udid: device.resolved)
        if let postDelay, postDelay > 0 {
            try await HostWait.pause(for: .seconds(postDelay))
        }
        var execution = ExecutionResult(commandAdvisory: advisory)
        execution.settle = await watch?.observe()
        return execution
    }

    func physicalInput(width: Double, height: Double) -> DeviceInputRequest.Input {
        let stroke = preset.strokes(
            screenWidth: width, screenHeight: height, scale: scale, centerX: centerX, centerY: centerY, radius: radius)[0]
        let duration = duration ?? preset.defaultDuration
        guard preset.isMultiTouch else {
            return .swipe(
                from: DevicePoint(x: stroke.startX, y: stroke.startY), to: DevicePoint(x: stroke.endX, y: stroke.endY),
                duration: duration, delta: delta ?? preset.defaultDelta)
        }
        let center = DevicePoint(x: centerX ?? width / 2, y: centerY ?? height / 2)
        let radius = stroke.startX - center.x
        return .pinch(center: center, radius: radius, scale: (stroke.endX - center.x) / radius, duration: duration)
    }

    func physicalFormRejection() -> TargetCapabilityError? {
        if coordinateSpace == .native { return Tap.nativeSpaceRejection(verb: "gesture") }
        if [.rotateCw, .rotateCcw].contains(preset) {
            return .physicalIOS(
                verb: "gesture \(preset.rawValue)",
                reason: "two fingers there can only move on a straight line.",
                alternative: "Use a control of the app that turns the content, if it has one.")
        }
        if preset.isMultiTouch, steps != 10 || stepMs != nil {
            return .physicalIOS(
                verb: "gesture --steps/--step-ms",
                reason: "the input module there chooses the steps.",
                alternative: "Use --duration.")
        }
        return Tap.durationRejection(verb: "gesture", duration)
    }

    private func executeIOSSim() async throws -> ExecutionResult {
        let sub = makeIOSSubcommand()
        return try await sub.execute()
    }

    /// Construct the backend command and copy every parsed flag across.
    /// A missed field stays in ArgumentParser's wrapper-definition state
    /// and traps on first read (#42) — pinned by
    /// `ForwarderInitializationGuardTests`.
    func makeIOSSubcommand() -> IOSSimGestureCommand {
        var sub = IOSSimGestureCommand()
        sub.preset = preset
        sub.screenWidth = screenWidth
        sub.screenHeight = screenHeight
        sub.duration = duration
        sub.delta = delta
        sub.scale = scale
        sub.angle = angle
        sub.centerX = centerX
        sub.centerY = centerY
        sub.radius = radius
        sub.steps = steps
        sub.stepMs = stepMs
        sub.preDelay = preDelay
        sub.postDelay = postDelay
        sub.coordinateSpace = coordinateSpace
        sub.device = device
        sub.settle = settle
        sub.json = json
        return sub
    }

    /// Android dispatch. Pre/post-delays use `Task.sleep` here (rather
    /// than the Thread.sleep used inside `AndroidGestureCommand
    /// .performGesture`) so the async runtime sees the cancellation
    /// point and `Ctrl+C` propagates cleanly. The bridge stroke itself
    /// is the shared body — same call shape as `sim-use android
    /// gesture`.
    private func executeAndroid() async throws -> ExecutionResult {
        // The caller's last read, before anything is sent.
        let watch = AndroidActionSettle.begin(udid: device.resolved, options: settle)
        if let preDelay, preDelay > 0 {
            try await HostWait.pause(for: .seconds(preDelay))
        }
        try AndroidGestureCommand.performGesture(
            udid: device.resolved,
            preset: preset,
            screenWidth: screenWidth,
            screenHeight: screenHeight,
            duration: duration,
            scale: scale,
            angle: angle,
            centerX: centerX,
            centerY: centerY,
            radius: radius,
            preDelay: nil,
            postDelay: nil
        )
        if let postDelay, postDelay > 0 {
            try await HostWait.pause(for: .seconds(postDelay))
        }
        var execution = ExecutionResult()
        execution.settle = await watch?.observe()
        return execution
    }
}