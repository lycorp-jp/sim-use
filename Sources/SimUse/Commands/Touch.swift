// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import DeviceInputProtocol
import Foundation
import SimUseCore
import AndroidBackend
import iOSDeviceBackend
import iOSSimBackend

/// Top-level cross-platform `touch` verb. Owns the flag surface and
/// resolves the target platform, then delegates to the per-backend
/// command struct (`IOSSimTouchCommand` for iOS Simulator UDIDs,
/// `AndroidTouchCommand.performTouch` for adb serials) or, for a physical
/// iOS device, to `IOSDeviceInput`.
///
/// Platform support is asymmetric:
///   * iOS Simulator — full support, both the atomic form (`--down --up --delay`)
///     and the split form (separate `--down` or `--up` calls).
///   * Android and physical iOS devices — only the atomic form. Split
///     form is rejected during deferred-argument resolution with the
///     message of `SplitTouchRedirect`.
struct Touch: SimUseExecutableCommand {
    typealias ExecutionResult = IOSSimTouchCommand.ExecutionResult

    static let configuration = CommandConfiguration(
        abstract: "Perform precise touch down/up events at specific coordinates.",
        discussion: """
        Perform low-level touch events for advanced gesture control.
        You can either perform a single touch down, touch up, or both.

        Examples:
          sim-use touch --x 100 --y 200 --down --udid SIMULATOR_UDID        # Touch down at (100, 200)
          sim-use touch --x 100 --y 200 --up --udid SIMULATOR_UDID          # Touch up at (100, 200)
          sim-use touch --x 100 --y 200 --down --up --udid SIMULATOR_UDID   # Touch down then up (like tap)
          sim-use touch --x 100 --y 200 --down --up --delay 1.0 --udid SIMULATOR_UDID # Long press (hold for 1s)

        Platforms:
          * iOS Simulator — full support: both the atomic form (`--down --up --delay`)
            and the split form (separate `--down` then `--up` calls that
            hold a touch open across other commands).
          * Android — only the atomic form is supported. Android's gesture
            primitive (`AccessibilityService.dispatchGesture`) is one-shot;
            it has no API to keep a stroke open across separate calls.
            `--down` or `--up` alone will exit with a redirect to the
            atomic form.
          * Physical iOS devices — only the atomic form is supported, and
            `--delay` must be shorter than 5 seconds. One input is sent as a
            whole, so no touch stays open between two commands. `--down` or
            `--up` alone will exit with a redirect to the atomic form.
        """
    )

    @Option(name: [.customShort("x"), .customLong("x")], help: "The X coordinate of the touch point.")
    var pointX: Double

    @Option(name: [.customShort("y"), .customLong("y")], help: "The Y coordinate of the touch point.")
    var pointY: Double

    @Flag(name: .customLong("down"), help: "Perform touch down event.")
    var touchDown: Bool = false

    @Flag(name: .customLong("up"), help: "Perform touch up event.")
    var touchUp: Bool = false

    @Option(name: .customLong("delay"), help: "Delay between touch down and up events in seconds (if both are specified). On a physical iOS device it must be shorter than 5.")
    var delay: Double?

    @Option(name: .customLong("coordinate-space"), help: "iOS only: 'ui' (the default; visual space as printed by describe-ui, orientation-calibrated) or 'native' (iOS Simulator only; the device's native portrait points, no calibration). Android coordinates are always display space, which already rotates with the UI — the flag is accepted and ignored there.")
    var coordinateSpace: CoordinateSpace = .ui

    @OptionGroup var device: DeviceOptions

    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
        if PlatformRouter.looksLikeAndroid(device.resolved) {
            try rejectSplitForm(target: "Android")
        } else if case .iOSDevice = PlatformRouter.resolve(udid: device.resolved) {
            try rejectSplitForm(target: "physical iOS devices")
        }
    }

    private func rejectSplitForm(target: String) throws {
        if !(touchDown && touchUp) {
            // Not a `ValidationError`: after the parser, its text is lost.
            throw CLIError(errorDescription: SplitTouchRedirect.message(
                target: target, x: pointX, y: pointY, udid: device.resolved
            ))
        }
    }

    var simulatorUDIDForDaemon: String? { device.resolved }

    func format(_ result: ExecutionResult) -> CommandOutput { .empty }

    func validate() throws {
        try IOSSimTouchCommand.validateOptions(
            pointX: pointX, pointY: pointY,
            touchDown: touchDown,
            touchUp: touchUp,
            delay: delay,
            coordinateSpace: coordinateSpace
        )
    }

    func execute() async throws -> ExecutionResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try executeAndroid()
        case .iOSDevice:
            return try await executeIOSDevice()
        case .iOSSim, .none:
            return try await executeIOSSim()
        }
    }

    private func executeIOSSim() async throws -> ExecutionResult {
        let sub = makeIOSSubcommand()
        return try await sub.execute()
    }

    private func executeIOSDevice() async throws -> ExecutionResult {
        if let rejection = physicalFormRejection() { throw rejection }
        // The split form was refused in `resolveDeferredArguments`.
        let advisory = try await IOSDeviceInput.send(
            .tap(DevicePoint(x: pointX, y: pointY), hold: delay ?? 0.1), udid: device.resolved)
        return ExecutionResult(commandAdvisory: advisory)
    }

    func physicalFormRejection() -> TargetCapabilityError? {
        if coordinateSpace == .native { return Tap.nativeSpaceRejection(verb: "touch") }
        return Tap.durationRejection(verb: "touch", option: "--delay", delay)
    }

    /// Construct the backend command and copy every parsed flag across.
    /// A missed field stays in ArgumentParser's wrapper-definition state
    /// and traps on first read (#42) — pinned by
    /// `ForwarderInitializationGuardTests`.
    func makeIOSSubcommand() -> IOSSimTouchCommand {
        var sub = IOSSimTouchCommand()
        sub.pointX = pointX
        sub.pointY = pointY
        sub.touchDown = touchDown
        sub.touchUp = touchUp
        sub.coordinateSpace = coordinateSpace
        sub.delay = delay
        sub.device = device
        sub.json = json
        return sub
    }

    private func executeAndroid() throws -> ExecutionResult {
        // `resolveDeferredArguments` already rejected the split form on
        // Android; we know `touchDown && touchUp` by this point.
        try AndroidTouchCommand.performTouch(
            udid: device.resolved,
            x: pointX, y: pointY,
            delay: delay
        )
        return ExecutionResult()
    }
}