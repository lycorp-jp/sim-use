// SPDX-License-Identifier: Apache-2.0
import Foundation

/// The result that the caller expects from an action. The action confirms
/// it only when the screen before the action did not have it already.
public struct ActionExpectation: Sendable, Equatable {
    public struct Target: Sendable, Equatable {
        public let selector: WaitSelector
        /// The option as the caller typed it, for messages.
        public let option: String

        public init(selector: WaitSelector, option: String) {
            self.selector = selector
            self.option = option
        }
    }

    public var appears: Target?
    public var goes: Target?
    /// How long to look for the result. A screen that is still changing
    /// then can make the command take a little longer.
    public var timeout: TimeInterval

    public init(appears: Target?, goes: Target?, timeout: TimeInterval) {
        self.appears = appears
        self.goes = goes
        self.timeout = timeout
    }

    /// `before` is a fresh read, made before the action is sent. Throws
    /// when the action could not prove anything on that screen.
    public func begin(before: WaitSnapshot) throws -> ExpectationWatch {
        if let appears, let present = try appears.selector.matches(in: before.entries).first {
            throw ActionFailure(
                message: "Nothing was sent. \(appears.option) already matches \(present.role) \"\(present.label)\" on the screen, "
                    + "so it cannot show that the action worked.",
                hint: "Expect something that only the result shows, or use --expect-gone.",
                sent: false
            )
        }
        let leaving = try goes?.selector.matches(in: before.entries) ?? []
        if let goes, leaving.isEmpty {
            throw ActionFailure(
                message: "Nothing was sent. \(goes.option) matches no element on the screen, so it cannot show that the action worked.",
                hint: "Run `sim-use ui` to see the names on the screen, and name an element that goes away.",
                sent: false
            )
        }
        return ExpectationWatch(self, before: before, leaving: leaving)
    }
}

/// Compares each read after the action with the expectation.
public final class ExpectationWatch {
    let expectation: ActionExpectation
    /// The first read showed no element that needs a deep read, because it
    /// was not a complete one. Such an element can have been there before.
    private let missesDeepElements: Bool
    private let leaving: Outline.Entry?
    private let leavingIsDeep: Bool

    private var appeared: ExpectationResult.Element?
    private var gone: ExpectationResult.Element?
    /// Seconds from the end of the action to the latest read.
    private var latest: TimeInterval = 0

    init(_ expectation: ActionExpectation, before: WaitSnapshot, leaving: [Outline.Entry]) {
        self.expectation = expectation
        self.missesDeepElements = before.isPartial
        self.leaving = leaving.first
        self.leavingIsDeep = leaving.allSatisfy { $0.deep == true }
    }

    func note(_ snapshot: WaitSnapshot, at seconds: TimeInterval) throws {
        latest = seconds
        // One read is enough: a short message can be gone again on the next one.
        if appeared == nil, let target = expectation.appears {
            appeared = try target.selector.matches(in: snapshot.entries)
                .first { !(missesDeepElements && $0.deep == true) }
                .map { ExpectationResult.Element(role: $0.role, label: $0.label, frame: $0.frame, after: seconds) }
        }
        if let target = expectation.goes, let leaving {
            // A partial read does not list the elements of a deep read.
            let isGone = try target.selector.matches(in: snapshot.entries).isEmpty && !(snapshot.isPartial && leavingIsDeep)
            if !isGone {
                gone = nil
            } else if gone == nil {
                gone = ExpectationResult.Element(role: leaving.role, label: leaving.label, frame: nil, after: seconds)
            }
        }
    }

    /// Whether the reads up to now show the full result.
    var isMet: Bool {
        (expectation.appears == nil || appeared != nil) && (expectation.goes == nil || gone != nil)
    }

    /// When the last part of the result came.
    var metAt: TimeInterval? {
        isMet ? max(appeared?.after ?? 0, gone?.after ?? 0) : nil
    }

    public func result(_ settle: ActionObservation) -> ExpectationResult {
        // An element that appeared stays a proof when a later read fails.
        // One that went away can have come back.
        let isUnknown = settle.outcome == .unknown && !(isMet && expectation.goes == nil)
        guard isUnknown || !isMet else {
            return ExpectationResult(appeared: appeared, gone: gone)
        }
        guard !isUnknown else {
            return ExpectationResult(appeared: appeared, failure: .init(
                error: "The action was sent once, but its result is unknown: the screen could not be read"
                    + (settle.readError.map { " (\($0))" } ?? "") + ".",
                hint: "Run `sim-use ui` first. Do not send the action again before that."
            ))
        }
        let time = String(format: "%.1f", latest)
        var missing: [String] = []
        if appeared == nil, let target = expectation.appears { missing.append("no element matched \(target.option)") }
        if gone == nil, let target = expectation.goes { missing.append("an element still matches \(target.option)") }
        return ExpectationResult(appeared: appeared, gone: gone, failure: .init(
            error: "The action was sent once, but after \(time)s \(missing.joined(separator: " and ")).",
            hint: "Read what changed. Do not send the action again before you know what it did."
        ))
    }
}

/// What the reads after an action said about the expected result.
public struct ExpectationResult: Codable, Equatable, Sendable {
    public struct Element: Codable, Equatable, Sendable {
        public let role: String
        public let label: String
        /// Nil for an element that went away.
        public let frame: Outline.Frame?
        /// Seconds from the end of the action to the read that showed it.
        public let after: Double
    }

    public struct Failure: Codable, Equatable, Sendable {
        public let error: String
        public let hint: String
    }

    public var appeared: Element?
    public var gone: Element?
    /// Nil when the result is confirmed.
    public var failure: Failure?

    init(appeared: Element? = nil, gone: Element? = nil, failure: Failure? = nil) {
        self.appeared = appeared
        self.gone = gone
        self.failure = failure
    }

    /// The lines of the parts that were seen.
    var lines: [String] {
        func line(_ element: Element, _ verb: String) -> String {
            "confirmed: \(element.role) \"\(element.label)\" \(verb) after \(String(format: "%.2f", element.after))s"
        }
        return [appeared.map { line($0, "appeared") }, gone.map { line($0, "went away") }].compactMap { $0 }
    }
}

/// An action that did not give the result the caller asked for. It says
/// whether the action was sent, so that nobody has to guess that before the
/// next step.
public struct ActionFailure: LocalizedError, HintProviding, Equatable {
    public let message: String
    public let hint: String?
    public let sent: Bool
    public var settle: ActionObservation?

    public init(message: String, hint: String?, sent: Bool, settle: ActionObservation? = nil) {
        self.message = message
        self.hint = hint
        self.sent = sent
        self.settle = settle
    }

    public var errorDescription: String? { message }
}

/// A result of a command that ran to its end and still has to make the
/// command fail. The result goes through the daemon like any other one, and
/// the client prints it before it reports the failure.
public protocol ActionFailureProviding {
    var actionFailure: ActionFailure? { get }
}

extension ActionFailure {
    /// Nil when nothing was expected, or when the result is confirmed.
    public init?(expect: ExpectationResult?, settle: ActionObservation?) {
        guard let failure = expect?.failure else { return nil }
        self.init(message: failure.error, hint: failure.hint, sent: true, settle: settle)
    }
}
