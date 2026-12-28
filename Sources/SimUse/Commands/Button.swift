// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore
import AndroidBackend
import iOSDeviceBackend
import iOSSimBackend

/// Top-level cross-platform `button` verb. Owns the flag surface and
/// resolves the target platform, then delegates to the per-backend
/// command (`IOSSimButtonCommand` for iOS Simulator UDIDs,
/// `AndroidButtonCommand.performPress` for adb serials).
///
/// The cross-platform `ButtonType` enum (re-exported from
/// iOSSimBackend) declares which subset of buttons exists on each
/// platform — both backends produce a clear "not supported on
/// <platform>" error when the user picks an action their device
/// doesn't have.
struct Button: SimUseExecutableCommand {
    typealias ExecutionResult = IOSSimButtonCommand.ExecutionResult

    static let configuration = CommandConfiguration(
        abstract: "Press a hardware button on the simulator or Android device.",
        discussion: """
        iOS:     home, lock, apple-pay (Indigo only), side-button, siri
        Android: home, back, lock, recents

        Examples:
          sim-use button home --udid SIMULATOR_UDID
          sim-use button lock --duration 2.0 --udid SIMULATOR_UDID
          sim-use button back --udid emulator-5554
        """
    )

    @Argument(help: "The button to press.")
    var buttonType: ButtonType

    @Option(name: .customLong("duration"), help: "Duration to hold the button in seconds (iOS only; ignored for Android).")
    var duration: Double?

    @OptionGroup var device: DeviceOptions

    @OptionGroup var settle: SettleOptions

    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    var simulatorUDIDForDaemon: String? { device.resolved }

    func format(_ result: ExecutionResult) -> CommandOutput {
        CommandOutput.line("✓ \(buttonType.description) press completed successfully").adding(result.settle)
    }

    func validate() throws {
        try IOSSimButtonCommand.validateOptions(duration: duration)
    }

    func execute() async throws -> ExecutionResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try await executeAndroid()
        case .iOSDevice:
            guard buttonType == .home, duration == nil else {
                throw TargetCapabilityError.physicalIOS(
                    verb: duration == nil ? "button \(buttonType.rawValue)" : "button --duration",
                    reason: "only a short press of the Home button is available.",
                    alternative: "Use `sim-use button home`, or press the button on the device."
                )
            }
            let watch = PhysicalActionSettle.begin(udid: device.resolved, options: settle)
            var execution = ExecutionResult(commandAdvisory: try await IOSDeviceInput.send(.home, udid: device.resolved))
            execution.settle = await watch?.observe()
            return execution
        case .iOSSim, .none:
            return try await executeIOSSim()
        }
    }

    private func executeIOSSim() async throws -> ExecutionResult {
        let sub = makeIOSSubcommand()
        return try await sub.execute()
    }

    /// Construct the backend command and copy every parsed flag across.
    /// A missed field stays in ArgumentParser's wrapper-definition state
    /// and traps on first read (#42) — pinned by
    /// `ForwarderInitializationGuardTests`.
    func makeIOSSubcommand() -> IOSSimButtonCommand {
        var sub = IOSSimButtonCommand()
        sub.buttonType = buttonType
        sub.duration = duration
        sub.device = device
        sub.settle = settle
        sub.json = json
        return sub
    }

    private func executeAndroid() async throws -> ExecutionResult {
        // The caller's last read, before anything is sent.
        let watch = AndroidActionSettle.begin(udid: device.resolved, options: settle)
        guard let keyCode = buttonType.androidKeyCode else {
            throw CLIError(errorDescription:
                "`button \(buttonType.rawValue)` is not supported on Android. Supported on Android: \(ButtonType.supportedOnAndroidList). For iOS UDIDs use one of: \(ButtonType.supportedOnIOSList)."
            )
        }
        if duration != nil {
            // Android dispatch goes through `GLOBAL_ACTION_*` on the
            // a11y service, which is instantaneous — there's no
            // "hold for N seconds" semantic to honour.
            OutputStreamWriter.write("warning: --duration is ignored on Android (global-action dispatch is instantaneous)\n", to: .standardError)
        }
        try AndroidButtonCommand.performPress(udid: device.resolved, keyCode: keyCode)
        var execution = ExecutionResult()
        execution.settle = await watch?.observe()
        return execution
    }
}