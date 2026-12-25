// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation

/// The flags of `wait`, shared by the top-level verb and both platform
/// namespaces so the three surfaces cannot drift.
public struct WaitOptions: ParsableArguments {
    @Option(name: .customLong("id"), help: "Wait for the element with this identifier (iOS accessibility identifier; Android unique id or resource id).")
    public var elementID: String?

    @Option(name: .customLong("label"), help: "Wait for an element that shows exactly this name in `ui`.")
    public var elementLabel: String?

    @Option(name: .customLong("label-contains"), help: "Wait for an element whose name contains this text (case-sensitive).")
    public var labelContains: String?

    @Option(name: .customLong("label-regex"), help: "Wait for an element whose name matches this regular expression.")
    public var labelRegex: String?

    @Option(name: .customLong("value"), help: "Wait for an element with exactly this value, such as the text in a field.")
    public var elementValue: String?

    @Option(name: .customLong("element-type"), help: "Only count elements of this type, such as Button or TextField. Needs one of the options above.")
    public var elementType: String?

    @Flag(name: .customLong("absent"), help: "Wait until no element matches, instead of until one does.")
    public var absent: Bool = false

    @Flag(name: .customLong("stable"), help: "Wait until the screen stops changing. With a selector, the selector is checked first.")
    public var stable: Bool = false

    @Option(name: .customLong("quiet"), help: "With --stable: seconds the screen must stay unchanged. Default 0.5.")
    public var quiet: Double?

    @Option(name: .customLong("timeout"), help: "Seconds to wait before giving up.")
    public var timeout: Double = 5

    @Option(name: .customLong("poll-interval"), help: "Seconds between reads of the screen.")
    public var pollInterval: Double = 0.25

    public init() {}

    public var selector: WaitSelector {
        WaitSelector(
            id: elementID,
            label: elementLabel,
            labelContains: labelContains,
            labelRegex: labelRegex,
            value: elementValue,
            elementType: elementType
        )
    }

    /// Checks that can be made before any read, so a bad command line
    /// fails on the caller's side with the usage text.
    public func validateOptions() throws {
        let selector = self.selector
        if selector.isEmpty && !stable {
            throw ValidationError(WaitError.nothingToWaitFor.errorDescription ?? "Nothing to wait for.")
        }
        if selector.isEmpty && elementType != nil {
            throw ValidationError("--element-type narrows a selector; add --id, --label, --label-contains, --label-regex or --value.")
        }
        if selector.isEmpty && absent {
            throw ValidationError("--absent needs a selector to wait on.")
        }
        if quiet != nil && !stable {
            throw ValidationError("--quiet only applies with --stable.")
        }
        for (flag, value) in [("--timeout", timeout), ("--poll-interval", pollInterval), ("--quiet", quiet ?? 1)]
        where !value.isFinite || value <= 0 {
            throw ValidationError(WaitError.invalidDuration(flag: flag).errorDescription ?? "\(flag) must be above 0.")
        }
        if let labelRegex {
            do {
                _ = try NSRegularExpression(pattern: labelRegex)
            } catch {
                throw ValidationError(
                    WaitError.invalidPattern(pattern: labelRegex, reason: error.localizedDescription).errorDescription ?? "Invalid --label-regex."
                )
            }
        }
    }

    public func request(defaultQuiet: TimeInterval) -> WaitRequest {
        let selector = self.selector
        return WaitRequest(
            selector: selector.isEmpty ? nil : selector,
            absent: absent,
            stable: stable,
            quiet: quiet ?? defaultQuiet,
            timeout: timeout,
            pollInterval: pollInterval
        )
    }

    /// The help text the three `wait` commands share.
    public static let discussion = """
        Reads the screen until a condition holds, then prints how long it took. \
        Nothing is sent to the device. Use it instead of `sleep` after an action \
        whose result arrives late: a page that loads, a list that fills, a dialog \
        that closes.

        Wait for an element (the names are the ones `ui` prints):
          sim-use wait --label "Save" --device <id>
          sim-use wait --id submitButton --element-type Button --device <id>

        Wait for an element to go away:
          sim-use wait --label "Loading…" --absent --device <id>

        Wait for the screen to stop changing:
          sim-use wait --stable --device <id>
          sim-use wait --label "Done" --stable --device <id>   # appears, then rests

        Stable is about the outline, not the pixels: two reads at least --quiet \
        seconds apart list the same elements in the same places. An animation \
        or a video that changes no element does not delay it, and a value that \
        changes more slowly than --quiet does not prevent it. Stable also \
        cannot know that a change is still to come, and it can hold in the \
        middle of a long animation: after an action, wait for its result, not \
        for --stable alone.

        When an action opens another page, wait with --absent for an element \
        that only the old page has and that really goes away. Elements of the \
        new page can be listed while the old page is still there.

        Exit code 0 when the condition held. On a timeout the command fails and \
        says what the last read showed. `wait` does not renumber the `@N` of your \
        last `ui`; if the screen changed since then, read it again before you \
        use them.
        """
}
