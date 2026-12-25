// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// `sim-use android type` — set text on the focused EditText via
/// `/keyboard/input` (`ACTION_SET_TEXT`).
///
/// Defaults align with the cross-platform `sim-use type` verb,
/// which appends at caret (matching iOS HID's natural append
/// behaviour). Pass `--clear` to replace the field's existing
/// content before the new text lands.
public struct AndroidTypeCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "type",
        abstract: "Set text on the currently focused EditText (appends at caret by default)."
    )

    @OptionGroup public var device: AndroidDeviceOptions

    @OptionGroup public var settle: SettleOptions

    @Argument(help: "Text to send.")
    public var text: String?

    @Flag(name: .customLong("stdin"), help: "Read exact UTF-8 text from standard input.")
    public var useStdin: Bool = false

    @Flag(name: .customLong("clear"), help: "Clear the existing text before typing (replace mode). Default appends at the caret — same shape as iOS HID's `sim-use type`.")
    public var clear: Bool = false

    @Flag(name: .customLong("json"), help: "Emit the unified `{ok, data: {}}` envelope on success.")
    public var jsonOutput: Bool = false

    public init() {}

    public struct ExecutionResult: Codable {
        /// What the screen did after the action. Nil with `--no-wait`.
        public var settle: ActionObservation? = nil
        public init() {}
    }

    public var simulatorUDIDForDaemon: String? { device.resolved }

    public func validate() throws {
        if useStdin && text != nil {
            throw ValidationError("Specify only one input source: text or --stdin.")
        }
        if !useStdin && text == nil {
            throw ValidationError("Provide text or use --stdin.")
        }
    }

    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
        if useStdin && text == nil {
            text = try StandardInputText.read()
        }
    }

    public func daemonArguments(from arguments: [String]) throws -> [String] {
        guard useStdin else { return arguments }
        return DaemonInlineInput.inliningText(try resolvedText(), into: arguments)
    }

    private func resolvedText() throws -> String {
        guard let text else {
            throw CLIError(errorDescription: "Text input has not been resolved.")
        }
        return text
    }

    public func execute() async throws -> ExecutionResult {
        let watch = AndroidActionSettle.begin(udid: device.resolved, options: settle)
        try Self.performType(udid: device.resolved, text: resolvedText(), clear: clear)
        var result = ExecutionResult()
        // The changed lines would carry the typed text back.
        result.settle = await watch?.observe(withholdText: true)
        return result
    }

    public func format(_ result: ExecutionResult) -> CommandOutput {
        // `text.count` is grapheme-cluster count, not byte / scalar
        // count. Diagnostic names the unit explicitly so an agent
        // doesn't mis-read it as "characters" (Swift's "Character"
        // == grapheme cluster, but the colloquial meaning often
        // diverges — e.g. an emoji ZWJ sequence is 1 grapheme but
        // several scalars).
        CommandOutput(stderr: "type ok (graphemes=\(text?.count ?? 0), clear=\(clear))\n").adding(result.settle)
    }

    /// Reusable Android type entry point. Top-level cross-platform
    /// `Type` forwards here for Android UDIDs so both
    /// `sim-use android type` and `sim-use type` go through one body.
    /// Symmetric to `AndroidTapCommand.performTap`.
    public static func performType(
        udid: String,
        text: String,
        clear: Bool,
        controller: AndroidDeviceController = AndroidDeviceController()
    ) throws {
        let client = controller.bridge(serial: udid)
        do {
            try waitingForFocusedInput {
                try client.inputText(text, clear: clear)
            }
        } catch {
            throw friendlier(error)
        }
    }

    /// How long `type` keeps retrying while no field has input focus.
    static let focusWaitTimeout: TimeInterval = 5

    /// Bridge codes that mean "the tapped field is not ready yet".
    /// `no_focused_input`: nothing that takes text has input focus; the
    /// bridge touched no node. `input_rejected`: the focused field
    /// refused `ACTION_SET_TEXT`. On an emulator a field that has just
    /// taken focus refuses for a few hundred milliseconds more. A
    /// refusal means the bridge got no confirmation that the action
    /// ran; ten device runs in append mode showed no doubled text. The
    /// framework also answers "refused" when its own 5-second wait for
    /// the app times out, which uses up this window, so that case is
    /// not sent again. Timeouts and transport errors are never retried.
    static let fieldNotReadyCodes: Set<String> = ["no_focused_input", "input_rejected"]

    /// Run `attempt`, retrying while the bridge reports that no field is
    /// ready for text. A tap that opens a screen or reveals a field
    /// returns before the field can take text, so a `type` sent right
    /// after it used to fail outright.
    ///
    /// `timeout` bounds the retry window only: no attempt starts after
    /// it, but a bridge request in flight keeps its own timeout.
    static func waitingForFocusedInput(
        timeout: TimeInterval = focusWaitTimeout,
        pollInterval: TimeInterval = 0.2,
        uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleep: (TimeInterval) -> Void = { HostWait.blockingPoll(seconds: $0) },
        _ attempt: () throws -> Void
    ) throws {
        let deadline = uptime() + timeout
        while true {
            do {
                return try attempt()
            } catch let error as BridgeError {
                guard case .applicationError(_, let code?, _) = error, fieldNotReadyCodes.contains(code) else { throw error }
                let remaining = deadline - uptime()
                guard remaining > 0 else { throw error }
                sleep(min(pollInterval, remaining))
                guard uptime() <= deadline else { throw error }
            }
        }
    }

    /// Replace the bare bridge codes of a failed `type` with what the
    /// caller can do about them. Mirror of
    /// `AndroidPasteCommand.friendlier`.
    public static func friendlier(_ error: Error) -> Error {
        guard case BridgeError.applicationError(_, let code, _) = error else {
            return error
        }
        switch code {
        case "no_focused_input":
            return BridgeError.applicationError(
                status: "error",
                code: "no_focused_input",
                message: "No text field has input focus. Find the field's @N with `sim-use ui --device <serial>`, "
                    + "then run `sim-use tap @N --device <serial>`. Confirm focus and repeat the original type command "
                    + "with the same input and options (for example, `sim-use type --stdin --device <serial>`)."
            )
        case "input_rejected":
            return BridgeError.applicationError(
                status: "error",
                code: "input_rejected",
                message: "The focused field kept refusing the text (ACTION_SET_TEXT). Check with `sim-use ui` that the field is editable and enabled; for a custom editor try `sim-use paste`."
            )
        default:
            return error
        }
    }
}