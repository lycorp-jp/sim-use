// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore
import AndroidBackend
import iOSSimBackend

/// Top-level cross-platform `type` verb. Owns the flag surface and
/// resolves the target platform, then delegates to the per-backend
/// command (`IOSSimTypeCommand` for iOS Simulator UDIDs,
/// `AndroidTypeCommand.performType` for adb serials).
///
/// Android defaults to appending to the field's text. Callers wanting
/// replace-mode on Android should use `sim-use android type --clear`
/// directly.
struct Type: SimUseExecutableCommand {
    typealias ExecutionResult = TextCommandResult

    static let configuration = CommandConfiguration(
        abstract: "Type text by entering a sequence of characters.",
        discussion: """
        Input Methods:
        1. Direct text: sim-use type "Hello World" --udid UDID
        2. From stdin: printf '%s' "Hello World!" | sim-use type --stdin --udid UDID
        3. From file: sim-use type --file text.txt --udid UDID

        Examples:
        • Simple text: sim-use type "Hello World" --udid UDID
        • With spaces: sim-use type "Hello, how are you?" --udid UDID
        • Special characters: sim-use type 'Hello!' --udid UDID

        Shell Escaping Tips:
        • Use double quotes for text with spaces: "Hello World"
        • Use single quotes for text with special characters: 'Hello!'
        • For complex text or automation, prefer --stdin or --file methods

        Android accepts Unicode, including CJK and emoji, without the clipboard.

        Physical iOS devices: focus one field first. Type accepts up to 1024
        printable US ASCII characters. Use paste for Unicode. Check the field
        before any retry. Secure fields and --no-wait skip verification.

        iOS Simulator character support:
        • Only US keyboard characters are supported via HID keycodes
        • Supported: A-Z, a-z, 0-9, and symbols: !@#$%^&*()_+-={}[]|\\:";'<>?,./`~
        • Not supported: International characters (£€¥), accented letters (éñü), etc.
        • This is a limitation of the underlying HID keyboard protocol

        Note: iOS may apply smart punctuation spacing to some characters.
        """
    )

    @Argument(help: "The text to type. Use quotes for text with spaces or special characters.")
    var text: String?

    @Flag(name: .customLong("stdin"), help: "Read exact UTF-8 text from standard input.")
    var useStdin: Bool = false

    @Option(name: .customLong("file"), help: "Read text from the specified file.")
    var inputFile: String?

    @OptionGroup var device: DeviceOptions

    @OptionGroup var settle: SettleOptions

    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    var simulatorUDIDForDaemon: String? { device.resolved }

    func daemonArguments(from arguments: [String]) throws -> [String] {
        try IOSSimTypeCommand.daemonArguments(from: arguments, useStdin: useStdin, inputFile: inputFile)
    }

    func format(_ result: ExecutionResult) -> CommandOutput { result.output }

    func validate() throws {
        try IOSSimTypeCommand.validateOptions(text: text, useStdin: useStdin, inputFile: inputFile)
    }

    func execute() async throws -> ExecutionResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try await executeAndroid()
        case .iOSDevice:
            let input = try IOSSimPasteCommand.resolveInputText(text: text, useStdin: useStdin, inputFile: inputFile, logger: nil)
            return try await DeviceText.run(input, udid: device.resolved, paste: false, noWait: settle.noWait)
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
    /// `ForwarderInitializationGuardTests`.
    func makeIOSSubcommand() -> IOSSimTypeCommand {
        var sub = IOSSimTypeCommand()
        sub.text = text
        sub.useStdin = useStdin
        sub.inputFile = inputFile
        sub.device = device
        sub.settle = settle
        sub.json = json
        return sub
    }

    private func executeAndroid() async throws -> ExecutionResult {
        // The caller's last read, before anything is sent.
        let watch = AndroidActionSettle.begin(udid: device.resolved, options: settle)
        let inputText: String
        switch (text, useStdin, inputFile) {
        case (let positional?, false, nil):
            inputText = positional
        case (nil, true, nil):
            inputText = try StandardInputText.read()
        case (nil, false, let file?):
            inputText = try IOSSimTypeCommand.readFromFile(file)
        case (nil, false, nil):
            throw ValidationError("No input provided. Provide text as argument, or use --stdin, or --file.")
        default:
            throw ValidationError("Invalid input configuration.")
        }
        try AndroidTypeCommand.performType(udid: device.resolved, text: inputText, clear: false)
        var execution = ExecutionResult()
        execution.settle = await watch?.observe(withholdText: true)
        return execution
    }
}