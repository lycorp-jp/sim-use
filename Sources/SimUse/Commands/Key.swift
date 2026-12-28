// SPDX-License-Identifier: Apache-2.0
import AndroidBackend
import ArgumentParser
import iOSSimBackend
import SimUseCore

/// All three verbs route the same way. The device sees HID usages until
/// AndroidKeyboard translates them at the adb boundary.
struct KeyboardCommand<Keys: HIDKeyOptions>: SimUseExecutableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: Keys.verb, abstract: Keys.summary)
    }

    @OptionGroup var keys: Keys
    @OptionGroup var device: DeviceOptions
    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }
    var simulatorUDIDForDaemon: String? { device.resolved }
    var daemonAllowsTransientRetry: Bool { false }

    func validate() throws {
        _ = try keys.action
    }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    struct ExecutionResult: Codable {}
    func format(_ result: ExecutionResult) -> CommandOutput { .empty }

    func execute() async throws -> ExecutionResult {
        let action = try keys.action
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            try await AndroidKeyboard.send(action, serial: device.resolved)
        case .iOSDevice:
            throw TargetCapabilityError.physicalIOS(
                verb: Keys.verb,
                reason: "keyboard commands are not available on this target.",
                alternative: "Use type for text, or run this command on an iOS Simulator."
            )
        case .iOSSim, .none:
            try await SimulatorKeyboard.perform(action, udid: device.resolved)
        }
        return ExecutionResult()
    }
}
