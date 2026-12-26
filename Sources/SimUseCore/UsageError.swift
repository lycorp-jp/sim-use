// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A command line that is wrong, so nothing ran. The `usage` key of its
/// `--json` envelope separates it from a failure on the device.
struct UsageError: LocalizedError, HintProviding {
    let errorDescription: String?
    let hint: String?

    init(message: String, hint: String?) {
        errorDescription = message
        self.hint = hint
    }

    /// `text` is what the terminal gets: `Error: ` and the message, then
    /// the usage or a hint. Without `message`, the message is the first line.
    init(text: String, message: String? = nil) {
        func drop(_ prefix: String, from text: Substring) -> Substring {
            text.hasPrefix(prefix) ? text.dropFirst(prefix.count) : text
        }
        let body = drop("Error: ", from: text[...])
        let message = message ?? String(body.prefix { $0 != "\n" })
        let rest = drop(message, from: body).drop(while: \.isNewline)
        let hint = String(drop("Hint: ", from: rest)).trimmingCharacters(in: .newlines)
        self.init(message: message, hint: hint.isEmpty ? nil : hint)
    }

    /// True for `--json` at any place, also where the parser refuses it.
    /// After `--` it is a value, such as text to type.
    static func wantsJSON(_ arguments: some Sequence<String>) -> Bool {
        arguments.prefix { $0 != "--" }.contains("--json")
    }
}
