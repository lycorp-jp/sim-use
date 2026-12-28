// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import SimUseCore

public struct IOSSimKeySequenceCommand: SimUseExecutableCommand {
    public struct ExecutionResult: Codable {
        public init() {}
    }

    public static let configuration = CommandConfiguration(
        commandName: "key-sequence",
        abstract: "Press a sequence of keys by their keycodes on the iOS Simulator.",
        discussion: """
        Press multiple keys in sequence using their HID keycode values.
        Each key will be pressed and released before the next key is pressed.

        Examples:
          sim-use ios key-sequence --keycodes 11,8,15,15,18 --udid UDID   # Type "hello" (h=11, e=8, l=15, l=15, o=18)
          sim-use ios key-sequence --keycodes 40,40,40 --udid UDID        # Press Enter 3 times
        """
    )

    @Option(name: .customLong("keycodes"), help: "Comma-separated list of HID keycodes to press in sequence.")
    public var keycodesString: String

    @Option(name: .customLong("delay"), help: "Delay between key presses in seconds (default: 0.1).")
    public var delay: Double?

    @OptionGroup public var device: DeviceOptions

    @OptionGroup public var json: JSONOutputOptions

    public var jsonOutput: Bool { json.enabled }

    public init() {}

    public mutating func resolveDeferredArguments() throws {
        if let arg = try DeviceOptions.selectExplicit(device: device.device, udid: device.udid),
           PlatformRouter.looksLikeAndroid(arg) {
            // CLIError so the message survives our run() catch — see
            // IOSSimKeyCommand for the rationale.
            throw CLIError(errorDescription: HIDKeyCommandHelp.androidUnsupportedMessage(verb: "ios key-sequence", udid: arg))
        }
        try device.resolve()
    }

    public var simulatorUDIDForDaemon: String? { device.resolved }

    public func format(_ result: ExecutionResult) -> CommandOutput { .empty }

    var action: HIDKeyAction {
        get throws { try KeySequenceOptions.makeAction(keycodesString: keycodesString, delay: delay) }
    }

    public static func validateOptions(keycodesString: String, delay: Double?) throws {
        try SimulatorKeyboard.validate(KeySequenceOptions.makeAction(keycodesString: keycodesString, delay: delay))
    }

    public func validate() throws {
        try SimulatorKeyboard.validate(action)
    }

    public func execute() async throws -> ExecutionResult {
        try await SimulatorKeyboard.perform(action, udid: device.resolved)
        return ExecutionResult()
    }
}
