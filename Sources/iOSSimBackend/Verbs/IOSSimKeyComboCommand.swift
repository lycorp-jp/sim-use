// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import SimUseCore

public struct IOSSimKeyComboCommand: SimUseExecutableCommand {
    public struct ExecutionResult: Codable {
        public init() {}
    }

    public static let configuration = CommandConfiguration(
        commandName: "key-combo",
        abstract: "Press a key while holding one or more modifier keys on the iOS Simulator.",
        discussion: """
        Hold modifier keys and press another key as a single atomic operation.
        Modifier keys are held down, the target key is pressed and released,
        then modifier keys are released in reverse order (LIFO).

        Common modifier keycodes:
          224 - Left Control
          225 - Left Shift
          226 - Left Alt/Option
          227 - Left Command (GUI)
          228 - Right Control
          229 - Right Shift
          230 - Right Alt/Option
          231 - Right Command (GUI)

        Examples:
          sim-use ios key-combo --modifiers 227 --key 4 --udid UDID          # Cmd+A
          sim-use ios key-combo --modifiers 227 --key 6 --udid UDID          # Cmd+C
          sim-use ios key-combo --modifiers 227 --key 25 --udid UDID         # Cmd+V
          sim-use ios key-combo --modifiers 227,225 --key 4 --udid UDID      # Cmd+Shift+A
        """
    )

    @Option(name: .customLong("modifiers"), help: "Comma-separated list of modifier keycodes to hold (0-255).")
    public var modifiersString: String

    @Option(name: .customLong("key"), help: "The HID keycode to press while modifiers are held (0-255).")
    public var key: Int

    @OptionGroup public var device: DeviceOptions

    @OptionGroup public var json: JSONOutputOptions

    public var jsonOutput: Bool { json.enabled }

    public init() {}

    public mutating func resolveDeferredArguments() throws {
        if let arg = try DeviceOptions.selectExplicit(device: device.device, udid: device.udid),
           PlatformRouter.looksLikeAndroid(arg) {
            // CLIError so the message survives our run() catch — see
            // IOSSimKeyCommand for the rationale.
            throw CLIError(errorDescription: HIDKeyCommandHelp.androidUnsupportedMessage(verb: "ios key-combo", udid: arg))
        }
        try device.resolve()
    }

    public var simulatorUDIDForDaemon: String? { device.resolved }

    public func format(_ result: ExecutionResult) -> CommandOutput { .empty }

    var action: HIDKeyAction {
        get throws { try KeyComboOptions.makeAction(modifiersString: modifiersString, key: key) }
    }

    public static func validateOptions(modifiersString: String, key: Int) throws {
        try SimulatorKeyboard.validate(KeyComboOptions.makeAction(modifiersString: modifiersString, key: key))
    }

    public func validate() throws {
        try SimulatorKeyboard.validate(action)
    }

    public func execute() async throws -> ExecutionResult {
        try await SimulatorKeyboard.perform(action, udid: device.resolved)
        return ExecutionResult()
    }
}
