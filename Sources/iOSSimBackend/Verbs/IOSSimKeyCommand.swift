// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import SimUseCore

public struct IOSSimKeyCommand: SimUseExecutableCommand {
    public struct ExecutionResult: Codable {
        public init() {}
    }

    public static let configuration = CommandConfiguration(
        commandName: "key",
        abstract: "Press a single key by keycode on the iOS Simulator.",
        discussion: """
        Press individual keys using their HID keycode values.

        Common keycodes:
          40 - Return/Enter
          42 - Backspace
          43 - Tab
          44 - Space
          58-67 - F1-F10
          224-231 - Modifier keys (Ctrl, Shift, Alt, etc.)

        Examples:
          sim-use ios key 40 --udid SIMULATOR_UDID                    # Press Enter
          sim-use ios key 44 --udid SIMULATOR_UDID                    # Press Space
          sim-use ios key 42 --duration 1.0 --udid SIMULATOR_UDID    # Hold Backspace for 1 second
        """
    )

    @Argument(help: "The HID keycode to press (0-255).")
    public var keycode: Int

    @Option(name: .customLong("duration"), help: "Duration to hold the key in seconds (optional).")
    public var duration: Double?

    @OptionGroup public var device: DeviceOptions

    @OptionGroup public var json: JSONOutputOptions

    public var jsonOutput: Bool { json.enabled }

    public init() {}

    public mutating func resolveDeferredArguments() throws {
        if let arg = try DeviceOptions.selectExplicit(device: device.device, udid: device.udid),
           PlatformRouter.looksLikeAndroid(arg) {
            // CLIError (not ArgumentParser.ValidationError) so the
            // message survives `SimUseExecutableCommand.run()`'s catch
            // block, which surfaces `error.localizedDescription`.
            // ValidationError doesn't supply a LocalizedError witness
            // and degrades to the opaque NSError bridge default.
            throw CLIError(errorDescription: HIDKeyCommandHelp.androidUnsupportedMessage(verb: "ios key", udid: arg))
        }
        try device.resolve()
    }

    public var simulatorUDIDForDaemon: String? { device.resolved }

    public func format(_ result: ExecutionResult) -> CommandOutput { .empty }

    var action: HIDKeyAction {
        get throws { try KeyOptions.makeAction(keycode: keycode, duration: duration) }
    }

    public static func validateOptions(keycode: Int, duration: Double?) throws {
        try SimulatorKeyboard.validate(KeyOptions.makeAction(keycode: keycode, duration: duration))
    }

    public func validate() throws {
        try SimulatorKeyboard.validate(action)
    }

    public func execute() async throws -> ExecutionResult {
        try await SimulatorKeyboard.perform(action, udid: device.resolved)
        return ExecutionResult()
    }
}
