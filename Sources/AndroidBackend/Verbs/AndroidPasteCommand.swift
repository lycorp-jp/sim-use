// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// Kept for scripts that invoke either Android paste command.
public struct AndroidPasteCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "paste",
        abstract: "Paste is unsupported on Android. Use sim-use type for Unicode text."
    )

    @OptionGroup public var device: AndroidDeviceOptions

    @OptionGroup public var settle: SettleOptions

    @Argument(help: "Text to paste.")
    public var text: String

    @Flag(name: .customLong("replace"), help: "For replacement use sim-use android type --clear instead.")
    public var replace: Bool = false

    @Flag(name: .customLong("json"), help: "Emit the error and recovery hint as JSON.")
    public var jsonOutput: Bool = false

    public init() {}

    public struct ExecutionResult: Codable {
        /// What the screen did after the action. Nil with `--no-wait`.
        public var settle: ActionObservation? = nil
        public init() {}
    }

    public static var unsupported: TargetCapabilityError {
        TargetCapabilityError(
            verb: "paste", target: "Android",
            reason: "clipboard untouched (paste_unsupported).",
            alternative: "Use `sim-use type --stdin --device <serial>`."
        )
    }

    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
        throw Self.unsupported
    }

    public func execute() async throws -> ExecutionResult {
        throw Self.unsupported
    }

    public func format(_ result: ExecutionResult) -> CommandOutput { .empty }

    /// Keep the public entry point source-compatible without contacting the bridge.
    public static func performPaste(
        udid: String,
        text: String,
        replace: Bool,
        controller: AndroidDeviceController = AndroidDeviceController()
    ) throws {
        throw unsupported
    }

    /// A legacy bridge error cannot guarantee that the clipboard is untouched.
    public static func friendlier(_ error: Error) -> Error {
        guard case BridgeError.applicationError(let status, let code, _) = error,
              code == "clipboard_write_failed" || code == "paste_unsupported" else {
            return error
        }
        return BridgeError.applicationError(
            status: status, code: code,
            message: "Paste failed. The text may remain on the clipboard. Use `sim-use type --stdin`."
        )
    }
}
