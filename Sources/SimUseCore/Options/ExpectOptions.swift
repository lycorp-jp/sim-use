// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation

/// The flags that name the result of an action, so that one command sends
/// the action and confirms what it did.
public struct ExpectOptions: ParsableArguments {
    @Option(name: .customLong("expect"), help: ArgumentHelp(
        "Confirm the result: after the action, an element that shows exactly this name in `ui` must appear. The command fails when it does not, and sends nothing when the element is already there. The action is never sent twice.",
        valueName: "name"
    ))
    public var label: String?

    @Option(name: .customLong("expect-id"), help: ArgumentHelp(
        "Like --expect, for the element with this identifier.", valueName: "id"
    ))
    public var elementID: String?

    @Option(name: .customLong("expect-label-contains"), help: ArgumentHelp(
        "Like --expect, for an element whose name contains this text (case-sensitive).", valueName: "text"
    ))
    public var labelContains: String?

    @Option(name: .customLong("expect-gone"), help: ArgumentHelp(
        "Confirm the result: an element with exactly this name is on the screen now and must go away. Best for a page change, with a name that only the old page has. Can be combined with --expect.",
        valueName: "name"
    ))
    public var gone: String?

    @Option(name: .customLong("expect-timeout"), help: ArgumentHelp(
        "Seconds to look for the expected result. Default 5.", valueName: "seconds"
    ))
    public var timeout: Double?

    public init() {}

    /// Nil when no result is named.
    public var expectation: ActionExpectation? {
        let appears: ActionExpectation.Target?
        if let label {
            appears = .init(selector: WaitSelector(label: label), option: "--expect \"\(label)\"")
        } else if let elementID {
            appears = .init(selector: WaitSelector(id: elementID), option: "--expect-id \"\(elementID)\"")
        } else if let labelContains {
            appears = .init(selector: WaitSelector(labelContains: labelContains), option: "--expect-label-contains \"\(labelContains)\"")
        } else {
            appears = nil
        }
        let goes = gone.map { ActionExpectation.Target(selector: WaitSelector(label: $0), option: "--expect-gone \"\($0)\"") }
        guard appears != nil || goes != nil else { return nil }
        return ActionExpectation(appears: appears, goes: goes, timeout: timeout ?? 5)
    }

    /// ArgumentParser does not validate nested groups: each surface calls this.
    public func validate(settle: SettleOptions) throws {
        let appearing = [("--expect", label), ("--expect-id", elementID), ("--expect-label-contains", labelContains)]
            .filter { $0.1 != nil }
        guard appearing.count <= 1 else {
            throw ValidationError("Use only one of --expect, --expect-id and --expect-label-contains.")
        }
        for (flag, value) in appearing + [("--expect-gone", gone)] {
            if let value, value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ValidationError("\(flag) must not be empty.")
            }
        }
        if let timeout {
            guard expectation != nil else {
                throw ValidationError("--expect-timeout needs --expect, --expect-id, --expect-label-contains or --expect-gone.")
            }
            guard timeout.isFinite, timeout > 0 else {
                throw ValidationError("--expect-timeout must be a finite number of seconds above 0.")
            }
        }
        if expectation != nil, settle.noWait {
            throw ValidationError("--no-wait returns before the result can be seen, so it cannot be combined with --expect options.")
        }
    }
}
