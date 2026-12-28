// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore
import AndroidBackend
import iOSSimBackend

/// Paste on iOS Simulator. Reject Android before the client inlines input for the daemon.
struct Paste: SimUseExecutableCommand {
    typealias ExecutionResult = TextCommandResult

    static let configuration = CommandConfiguration(
        abstract: "Paste UTF-8 text on an iOS simulator or physical iOS device.",
        discussion: IOSSimPasteCommand.configuration.discussion + "\n\n" + """
        Input methods (mutually exclusive):
          sim-use paste "Hello 日本語" --device UDID
          printf '%s' "$TEXT" | sim-use paste --stdin --device UDID
          sim-use paste --file input.txt --device UDID

        Examples:
          sim-use tap --id chatTextField --device UDID
          sim-use paste "ABC 日本語" --device UDID
          sim-use paste "NEW" --replace --device UDID
          sim-use paste "ABC" --via-menu --target-id chatTextField --device UDID

        Android paste is unsupported. Use sim-use type for Unicode text.
        Physical iOS devices: focus the field first. This overwrites the device
        clipboard and can sync to other devices. It sends Command-V once. If
        prompted, inspect the alert and the field before any further input.
        Menu and replacement options are for the simulator only.
        Always verify the resulting field with `sim-use ui`.
        """
    )

    @Argument(help: "The text to paste. Use quotes for text with spaces or special characters.")
    var text: String?

    @Flag(name: .customLong("stdin"), help: "Read text from standard input.")
    var useStdin: Bool = false

    @Option(name: .customLong("file"), help: "Read text from the specified file.")
    var inputFile: String?

    @Flag(name: .customLong("replace"), help: "Select all before pasting to replace the field's current content.")
    var replace: Bool = false

    @Flag(name: .customLong("via-menu"), help: "Long-press an explicit iOS target before native menu Paste. Requires --target-id or --target-x/y; neither mode requires a connected hardware keyboard.")
    var viaMenu: Bool = false

    @Option(name: .customLong("target-id"), help: "For --via-menu: AXUniqueId of the field to long-press. Resolves via the live AX tree.")
    var targetID: String?

    @Option(name: .customLong("target-x"), help: "For --via-menu: X coordinate to long-press.")
    var targetX: Double?

    @Option(name: .customLong("target-y"), help: "For --via-menu: Y coordinate to long-press.")
    var targetY: Double?

    @Option(name: .customLong("coordinate-space"), help: "iOS only, for --target-x/--target-y: 'ui' (the default; visual space as printed by describe-ui, orientation-calibrated) or 'native' (the device's native portrait points, no calibration).")
    var coordinateSpace: CoordinateSpace?

    @Option(name: .customLong("long-press-duration"), help: "Seconds to hold on the field for the edit menu to appear (default: 0.8).")
    var longPressDuration: Double = 0.8

    @Option(name: .customLong("menu-timeout"), help: "Seconds to wait for each edit-menu transition (default: 2.0).")
    var menuTimeout: Double = 2.0

    @OptionGroup var device: DeviceOptions

    @OptionGroup var settle: SettleOptions

    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
        if PlatformRouter.resolve(udid: device.resolved) == .android {
            throw AndroidPasteCommand.unsupported
        }
    }

    var simulatorUDIDForDaemon: String? { device.resolved }

    func daemonArguments(from arguments: [String]) throws -> [String] {
        try IOSSimPasteCommand.daemonArguments(from: arguments, useStdin: useStdin, inputFile: inputFile)
    }

    func format(_ result: ExecutionResult) -> CommandOutput { result.output }

    func validate() throws {
        try IOSSimPasteCommand.validateOptions(
            text: text, useStdin: useStdin, inputFile: inputFile,
            viaMenu: viaMenu,
            targetID: targetID,
            targetX: targetX, targetY: targetY,
            coordinateSpace: coordinateSpace,
            longPressDuration: longPressDuration, menuTimeout: menuTimeout
        )
    }

    func execute() async throws -> ExecutionResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            throw AndroidPasteCommand.unsupported
        case .iOSDevice:
            guard !replace, !viaMenu, longPressDuration == 0.8, menuTimeout == 2 else {
                throw TargetCapabilityError.physicalIOS(
                    verb: "paste", reason: "replacement and menu options require a simulator.",
                    alternative: "Focus the field and use `sim-use paste` without menu or replacement options.")
            }
            let input = try IOSSimPasteCommand.resolveInputText(text: text, useStdin: useStdin, inputFile: inputFile, logger: nil)
            return try await DeviceText.run(input, udid: device.resolved, paste: true, noWait: settle.noWait)
        case .iOSSim, .none:
            return try await executeIOSSim()
        }
    }

    private func executeIOSSim() async throws -> ExecutionResult {
        let sub = makeIOSSubcommand()
        return try await ExecutionResult(settle: sub.execute().settle)
    }

    /// Construct the backend command and copy every parsed flag across.
    /// A missed field stays in ArgumentParser's wrapper-definition state
    /// and traps on first read (#42) — pinned by
    /// `ForwarderInitializationGuardTests`. Also feeds `clientPreflight`,
    /// which previously copied only the three fields it read — a full
    /// copy means the preflight can never trap if it starts reading
    /// another field.
    func makeIOSSubcommand() -> IOSSimPasteCommand {
        var sub = IOSSimPasteCommand()
        sub.text = text
        sub.useStdin = useStdin
        sub.inputFile = inputFile
        sub.replace = replace
        sub.viaMenu = viaMenu
        sub.targetID = targetID
        sub.targetX = targetX
        sub.targetY = targetY
        sub.coordinateSpace = coordinateSpace
        sub.longPressDuration = longPressDuration
        sub.menuTimeout = menuTimeout
        sub.device = device
        sub.settle = settle
        sub.json = json
        return sub
    }
}
