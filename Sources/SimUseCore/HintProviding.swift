// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Opt-in protocol for errors that carry an actionable recovery hint.
/// When present, the hint surfaces in the `--json` error envelope so
/// agents can self-correct without re-parsing the human string.
public protocol HintProviding {
    var hint: String? { get }
}

/// Opt-in protocol for errors that a script must tell apart. The code is a
/// stable name in the `--json` error envelope.
public protocol CodeProviding {
    var code: String { get }
}

/// A refusal whose machine-readable code must survive a daemon round trip.
package struct CodedFailure: LocalizedError, HintProviding, CodeProviding {
    package let code: String
    package let errorDescription: String?
    package let hint: String?

    package init(code: String, errorDescription: String?, hint: String?) {
        self.code = code
        self.errorDescription = errorDescription
        self.hint = hint
    }
}
