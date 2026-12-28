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
    public var timeout: TimeInterval { expectation.timeout }
    private let before: WaitSnapshot
    private let leaving: Outline.Entry?
    /// The element that must go away is, or is also, in the deeper tree. Only
    /// a read of that tree can then show that it is gone.
    public let needsDeeperTree: Bool

    private var appeared: ExpectationResult.Element?
    private var gone: ExpectationResult.Element?
    /// Why the reads can neither show nor exclude a part of the result.
    private var unclearAppearance: String?
    private var unclearLeaving: String?

    init(_ expectation: ActionExpectation, before: WaitSnapshot, leaving: [Outline.Entry]) {
        self.expectation = expectation
        self.before = before
        self.leaving = leaving.first
        self.needsDeeperTree = leaving.contains { $0.deep == true }
    }

    /// `started` and `seconds` are the start and the end of the read. As in
    /// `wait`, a read that starts after the timeout cannot confirm anything.
    /// It can still show that an element came back.
    func note(_ snapshot: WaitSnapshot, started: TimeInterval, at seconds: TimeInterval) throws {
        let isInTime = started < expectation.timeout
        // One read is enough: a short message can be gone again on the next one.
        if appeared == nil, isInTime, let target = expectation.appears {
            let matches = try target.selector.matches(in: snapshot.entries)
            if let match = matches.first(where: { !(before.missesDeepElements && $0.deep == true) }) {
                appeared = ExpectationResult.Element(role: match.role, label: match.label, frame: match.frame, after: seconds)
            } else if !matches.isEmpty {
                unclearAppearance = "the read before it did not get the deeper tree, so \(target.option) can have been there; `--deep-read on` reads that tree also before the action"
            }
        }
        if let target = expectation.goes, let leaving {
            unclearLeaving = nil
            if try !target.selector.matches(in: snapshot.entries).isEmpty {
                gone = nil
            } else if snapshot.missesDeepElements, needsDeeperTree {
                // Not a sign that it came back: the next read decides.
                unclearLeaving = "the last read did not get the deeper tree, so \(target.option) can still be there"
            } else if snapshot.isIncomplete {
                unclearLeaving = "the last read did not get all elements of the web page, so \(target.option) can still be there"
            } else if gone == nil, isInTime {
                gone = ExpectationResult.Element(role: leaving.role, label: leaving.label, frame: nil, after: seconds)
            }
        }
    }

    /// Whether the reads up to now show the full result.
    var isMet: Bool {
        metAt != nil && unclearLeaving == nil
    }

    /// When the last part of the result came. The latest read can be unclear.
    var metAt: TimeInterval? {
        guard expectation.appears == nil || appeared != nil, expectation.goes == nil || gone != nil else { return nil }
        return max(appeared?.after ?? 0, gone?.after ?? 0)
    }

    public func result(_ settle: ActionObservation) -> ExpectationResult {
        func unknown(_ reason: String) -> ExpectationResult {
            ExpectationResult(appeared: appeared, failure: .init(
                error: "The action was sent once, but its result is unknown: \(reason).",
                hint: "Run `sim-use ui` first. Do not send the action again before that."
            ))
        }
        // An element that appeared stays a proof when a later read fails.
        // One that went away can have come back.
        if settle.outcome == .unknown, !(isMet && expectation.goes == nil) {
            return unknown("the screen could not be read" + (settle.readError.map { " (\($0))" } ?? ""))
        }
        guard !isMet else { return ExpectationResult(appeared: appeared, gone: gone) }

        var missing: [String] = []
        if appeared == nil, unclearAppearance == nil, let target = expectation.appears {
            missing.append("no element matched \(target.option)")
        }
        if gone == nil, unclearLeaving == nil, let target = expectation.goes {
            missing.append("the element of \(target.option) did not go away for good")
        }
        guard !missing.isEmpty else {
            return unknown([appeared == nil ? unclearAppearance : nil, unclearLeaving].compactMap { $0 }.joined(separator: ", and "))
        }
        let time = String(format: "%g", expectation.timeout)
        return ExpectationResult(appeared: appeared, gone: gone, failure: .init(
            error: "The action was sent once, but in \(time)s \(missing.joined(separator: " and ")).",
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
