// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import DeviceInputProtocol
import Foundation
import SimUseCore
import AndroidBackend
import iOSDeviceBackend
import iOSSimBackend

/// Top-level cross-platform `swipe` verb. Owns the verb-specific flag
/// surface, resolves the target platform via `PlatformRouter`, then
/// delegates to the per-backend command struct (`IOSSimSwipeCommand`
/// for iOS UDIDs, `AndroidSwipeCommand.performSwipe` for adb
/// serials). Shared flag groups (`DeviceOptions`, `JSONOutputOptions`)
/// live in `SimUseCore/Options/` so the declaration is identical to
/// the one consumed by `sim-use ios swipe`.
struct Swipe: SimUseExecutableCommand {
    typealias ExecutionResult = IOSSimSwipeCommand.ExecutionResult

    static let configuration = CommandConfiguration(
        abstract: "Perform a swipe gesture from one point to another on the screen."
    )

    @OptionGroup var coordinates: SwipeCoordinateOptions

    @Option(name: .customLong("coordinate-space"), help: "iOS only: 'ui' (the default; visual space as printed by describe-ui, orientation-calibrated per command) or 'native' (the device's native portrait points, no calibration). Android coordinates are always display space, which already rotates with the UI — the flag is accepted and ignored there.")
    var coordinateSpace: CoordinateSpace = .ui

    @Option(name: .customLong("duration"), help: "Duration of the swipe in seconds.")
    var duration: Double?

    @Option(name: .customLong("delta"), help: "Distance between touch points in pixels.")
    var delta: Double?

    @Option(name: .customLong("pre-delay"), help: "Delay before starting the swipe in seconds.")
    var preDelay: Double?

    @Option(name: .customLong("post-delay"), help: "Delay after completing the swipe in seconds.")
    var postDelay: Double?

    @OptionGroup var device: DeviceOptions

    @OptionGroup var settle: SettleOptions

    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    var simulatorUDIDForDaemon: String? { device.resolved }

    /// Mirror `Tap` / `Button`'s "✓ … completed successfully" line.
    /// Without this the cross-platform `sim-use swipe` is silent on
    /// success in non-JSON mode, which is inconsistent with the other
    /// verbs and surprised users during release testing. Coordinates
    /// are rendered as integers for compactness; the iOS HID layer
    /// happens to consume them as Doubles but the user-facing
    /// numbers stay readable.
    func format(_ result: ExecutionResult) -> CommandOutput {
        CommandOutput.line("✓ Swipe \(result.coordinates.displaySummary) completed successfully").adding(result.settle)
    }

    func validate() throws {
        _ = try coordinates.resolve()
        try IOSSimSwipeCommand.validateTimingOptions(
            duration: duration,
            delta: delta,
            preDelay: preDelay,
            postDelay: postDelay
        )
    }

    func resolvedCoordinates() throws -> SwipeCoordinates {
        try coordinates.resolve()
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

    private func executeIOSSim() async throws -> ExecutionResult {
        let sub = makeIOSSubcommand()
        return try await sub.execute()
    }

    private func executeIOSDevice() async throws -> ExecutionResult {
        if let rejection = physicalFormRejection() { throw rejection }
        let points = try coordinates.resolve()
        let watch = PhysicalActionSettle.begin(udid: device.resolved, options: settle)
        if let preDelay, preDelay > 0 {
            try await HostWait.pause(for: .seconds(preDelay))
        }
        let advisory = try await IOSDeviceInput.send(
            .swipe(
                from: DevicePoint(x: points.startX, y: points.startY), to: DevicePoint(x: points.endX, y: points.endY),
                duration: duration ?? 0.3, delta: delta ?? 10),
            udid: device.resolved)
        if let postDelay, postDelay > 0 {
            try await HostWait.pause(for: .seconds(postDelay))
        }
        var execution = ExecutionResult(coordinates: points, commandAdvisory: advisory)
        execution.settle = await watch?.observe()
        return execution
    }

    func physicalFormRejection() -> TargetCapabilityError? {
        if coordinateSpace == .native { return Tap.nativeSpaceRejection(verb: "swipe") }
        return Tap.durationRejection(verb: "swipe", duration)
    }

    /// Construct the backend command and copy every parsed flag across.
    /// A missed field stays in ArgumentParser's wrapper-definition state
    /// and traps on first read (#42) — pinned by
    /// `ForwarderInitializationGuardTests`.
    func makeIOSSubcommand() -> IOSSimSwipeCommand {
        var sub = IOSSimSwipeCommand()
        sub.coordinates = coordinates
        sub.coordinateSpace = coordinateSpace
        sub.duration = duration
        sub.delta = delta
        sub.preDelay = preDelay
        sub.postDelay = postDelay
        sub.device = device
        sub.settle = settle
        sub.json = json
        return sub
    }

    /// Android dispatch. `duration` (iOS seconds) is re-mapped to
    /// milliseconds (Android bridge unit). `--delta` is iOS-HID
    /// granularity and has no Android equivalent (dispatchGesture
    /// interpolates internally), so it's silently ignored here.
    /// `pre-delay` / `post-delay` honored via `Task.sleep` around
    /// the bridge call — mirrors `Gesture.swift`'s `executeAndroid`.
    private func executeAndroid() async throws -> ExecutionResult {
        // The caller's last read, before anything is sent.
        let watch = AndroidActionSettle.begin(udid: device.resolved, options: settle)
        let coords = try coordinates.resolve()
        let durationMs = max(1, Int((duration ?? 0.3) * 1000))
        if let preDelay, preDelay > 0 {
            try await HostWait.pause(for: .seconds(preDelay))
        }
        try AndroidSwipeCommand.performSwipe(
            udid: device.resolved,
            startX: coords.roundedStartX,
            startY: coords.roundedStartY,
            endX: coords.roundedEndX,
            endY: coords.roundedEndY,
            durationMs: durationMs
        )
        if let postDelay, postDelay > 0 {
            try await HostWait.pause(for: .seconds(postDelay))
        }
        var execution = ExecutionResult(coordinates: coords)
        execution.settle = await watch?.observe()
        return execution
    }
}
