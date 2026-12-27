// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Which elements a `wait` looks for. All given fields must match the
/// same outline entry. The entries are the ones `ui` prints, so an agent
/// waits on the names it can see.
public struct WaitSelector: Sendable, Equatable {
    public var id: String?
    public var label: String?
    public var labelContains: String?
    public var labelRegex: String?
    public var value: String?
    public var elementType: String?

    public init(
        id: String? = nil,
        label: String? = nil,
        labelContains: String? = nil,
        labelRegex: String? = nil,
        value: String? = nil,
        elementType: String? = nil
    ) {
        self.id = id
        self.label = label
        self.labelContains = labelContains
        self.labelRegex = labelRegex
        self.value = value
        self.elementType = elementType
    }

    /// True when no text or identifier field is set. `elementType` alone
    /// narrows a match and is not a selector.
    public var isEmpty: Bool {
        id == nil && label == nil && labelContains == nil && labelRegex == nil && value == nil
    }

    /// One line for messages, in the flags the caller typed.
    public var summary: String {
        var parts: [String] = []
        if let id { parts.append("--id '\(id)'") }
        if let label { parts.append("--label '\(label)'") }
        if let labelContains { parts.append("--label-contains '\(labelContains)'") }
        if let labelRegex { parts.append("--label-regex '\(labelRegex)'") }
        if let value { parts.append("--value '\(value)'") }
        if let elementType { parts.append("--element-type \(elementType)") }
        return parts.joined(separator: " ")
    }

    /// Every entry that matches. Several matches still count as present:
    /// `wait` answers whether something is on screen, not which one to tap.
    public func matches(in entries: [Outline.Entry]) throws -> [Outline.Entry] {
        var candidates = entries
        if let id {
            // Same order as the tap selectors: the developer-set identifier
            // first, the Android resource id only when no identifier matched.
            let byUniqueId = candidates.filter { $0.uniqueId == id }
            candidates = byUniqueId.isEmpty ? candidates.filter { $0.resourceId == id } : byUniqueId
        }
        if let label {
            candidates = SelectorTextMatcher.filterEquals(candidates, query: label) { $0.label }
        }
        if let labelContains {
            candidates = SelectorTextMatcher.filterContains(candidates, needle: labelContains) { $0.label }
        }
        if let labelRegex {
            let regex: NSRegularExpression
            do {
                regex = try NSRegularExpression(pattern: labelRegex)
            } catch {
                throw WaitError.invalidPattern(pattern: labelRegex, reason: error.localizedDescription)
            }
            candidates = candidates.filter { entry in
                let range = NSRange(entry.label.startIndex..., in: entry.label)
                return regex.firstMatch(in: entry.label, range: range) != nil
            }
        }
        if let value {
            candidates = SelectorTextMatcher.filterEquals(candidates, query: value) { $0.value }
        }
        if let elementType {
            candidates = candidates.filter { $0.role.caseInsensitiveCompare(elementType) == .orderedSame }
        }
        return candidates
    }
}

/// What one `wait` call waits for. With both a selector and `stable`, the
/// selector comes first and the screen must then stay unchanged.
public struct WaitRequest: Sendable, Equatable {
    public var selector: WaitSelector?
    public var absent: Bool
    public var stable: Bool
    /// How long the screen must stay unchanged to count as stable.
    public var quiet: TimeInterval
    public var timeout: TimeInterval
    public var pollInterval: TimeInterval

    public init(
        selector: WaitSelector?,
        absent: Bool,
        stable: Bool,
        quiet: TimeInterval,
        timeout: TimeInterval,
        pollInterval: TimeInterval
    ) {
        self.selector = selector
        self.absent = absent
        self.stable = stable
        self.quiet = quiet
        self.timeout = timeout
        self.pollInterval = pollInterval
    }
}

/// One read of the screen.
public struct WaitSnapshot: Sendable {
    public let appLabel: String
    public let entries: [Outline.Entry]
    /// Whether the elements that only a deep read finds count when two reads are compared.
    let comparesDeepElements: Bool
    /// A deep read of this screen can have more elements. The screen then does not count as stable yet.
    let isPartial: Bool
    /// This read did not get the deeper tree, for any reason. The screen can
    /// count as stable then, but nothing is known about the elements of that tree.
    let missesDeepElements: Bool
    /// Elements of a web page can be missing. The screen can count as stable
    /// then, but a missing element is not a sign that it is gone.
    let isIncomplete: Bool
    /// Compared instead of `entries` by a reader that gives it with each read.
    let digest: Int?
    let elementCount: Int

    /// A read that only shows whether the screen moves. `isFinal` tells that
    /// no better read of this screen comes.
    public init(appLabel: String, digest: Int, elementCount: Int, isFinal: Bool) {
        self.appLabel = appLabel
        self.digest = digest
        self.elementCount = elementCount
        (entries, comparesDeepElements, isPartial) = ([], true, !isFinal)
        (missesDeepElements, isIncomplete) = (true, true)
    }

    public init(
        appLabel: String, entries: [Outline.Entry], comparesDeepElements: Bool = true, isPartial: Bool = false,
        missesDeepElements: Bool = false, isIncomplete: Bool = false, digest: Int? = nil
    ) {
        self.appLabel = appLabel
        self.entries = entries
        self.comparesDeepElements = comparesDeepElements
        self.isPartial = isPartial
        self.missesDeepElements = missesDeepElements || isPartial
        self.isIncomplete = isIncomplete
        self.digest = digest
        elementCount = entries.count
    }

    /// What must be equal for two reads to show the same screen. The `@N`
    /// numbers are left out: they are positions in the list, and the list
    /// order is already compared.
    var signature: Signature {
        if let digest { return Signature(elements: [], digest: digest) }
        return Signature(elements: entries.filter { comparesDeepElements || $0.deep != true }.map {
            Signature.Element(
                role: $0.role, label: $0.label, value: $0.value, frame: $0.frame,
                states: $0.states, uniqueId: $0.uniqueId, resourceId: $0.resourceId
            )
        }, digest: nil)
    }

    struct Signature: Equatable {
        let elements: [Element]
        let digest: Int?

        struct Element: Equatable {
            let role: String
            let label: String
            let value: String?
            let frame: Outline.Frame
            let states: [String]
            let uniqueId: String?
            let resourceId: String?
        }
    }
}

/// The `data` of a successful `wait`. The same shape on iOS and Android.
public struct WaitResult: Codable, Equatable, Sendable {
    public struct Element: Codable, Equatable, Sendable {
        public let role: String
        public let label: String
        public let frame: Outline.Frame

        public init(role: String, label: String, frame: Outline.Frame) {
            self.role = role
            self.label = label
            self.frame = frame
        }
    }

    public var platform: String
    /// `present`, `absent`, `stable`, or two joined with `+`.
    public let condition: String
    /// Seconds from the start of the wait until the condition held.
    public let elapsed: Double
    /// How many times the screen was read.
    public let reads: Int
    /// The first matching element, for a wait that looked for one.
    public let element: Element?
    /// How many elements matched the selector on the last read.
    public let matchCount: Int?
    /// How many times the screen differed from the read before it while
    /// waiting for it to be stable.
    public let changes: Int?

    public init(
        platform: String = "",
        condition: String,
        elapsed: Double,
        reads: Int,
        element: Element?,
        matchCount: Int?,
        changes: Int?
    ) {
        self.platform = platform
        self.condition = condition
        self.elapsed = elapsed
        self.reads = reads
        self.element = element
        self.matchCount = matchCount
        self.changes = changes
    }

    /// The one line a successful wait prints.
    public var line: String {
        let seconds = String(format: "%.2f", elapsed)
        var parts: [String] = []
        if let element {
            let f = element.frame
            parts.append("found \(element.role) \"\(element.label)\" (\(f.x),\(f.y) \(f.width)x\(f.height))")
            if let matchCount, matchCount > 1 {
                parts.append("first of \(matchCount) matches")
            }
        } else if condition.hasPrefix("absent") {
            parts.append("gone")
        }
        if condition.hasSuffix("stable") {
            parts.append("stable")
        }
        return parts.joined(separator: ", ") + " after \(seconds)s (\(reads) \(reads == 1 ? "read" : "reads"))"
    }
}

public enum WaitError: LocalizedError, HintProviding, Equatable {
    case nothingToWaitFor
    case invalidPattern(pattern: String, reason: String)
    case invalidDuration(flag: String)
    /// The selector condition did not hold at the deadline.
    case timedOut(selector: String, absent: Bool, timeout: TimeInterval, reads: Int, appLabel: String, entryCount: Int, matchCount: Int)
    /// No element matched, but the read did not have all elements of the screen.
    case absenceUnproven(selector: String, timeout: TimeInterval, reads: Int)
    /// The outline was not seen unchanged for the quiet time before the
    /// deadline. `changes` is how often it differed from the read before;
    /// with 0 the deadline came before two reads far enough apart.
    case notStable(timeout: TimeInterval, quiet: TimeInterval, reads: Int, changes: Int, appLabel: String, entryCount: Int)

    public var errorDescription: String? {
        switch self {
        case .nothingToWaitFor:
            return "Nothing to wait for: pass a selector (--id, --label, --label-contains, --label-regex or --value), or --stable."
        case .invalidPattern(let pattern, let reason):
            return "--label-regex '\(pattern)' is not a valid regular expression: \(reason)"
        case .invalidDuration(let flag):
            return "\(flag) must be a finite number of seconds above 0."
        case .timedOut(let selector, let absent, let timeout, let reads, let appLabel, let entryCount, let matchCount):
            let seconds = String(format: "%g", timeout)
            if absent {
                return "Timed out after \(seconds)s: \(matchCount) element(s) still match \(selector). "
                    + "Last screen: \(appLabel), \(entryCount) elements, read \(reads) time(s)."
            }
            return "Timed out after \(seconds)s: no element matched \(selector). "
                + "Last screen: \(appLabel), \(entryCount) elements, read \(reads) time(s)."
        case .absenceUnproven(let selector, let timeout, let reads):
            return "Timed out after \(String(format: "%g", timeout))s: no element matched \(selector), but not all elements of the web page "
                + "could be read, so it can still be there. The screen was read \(reads) time(s)."
        case .notStable(let timeout, let quiet, let reads, let changes, let appLabel, let entryCount):
            let last = "Last screen: \(appLabel), \(entryCount) elements, read \(reads) time(s)."
            if changes == 0 {
                return "Timed out after \(String(format: "%g", timeout))s before two reads \(String(format: "%g", quiet))s apart "
                    + "could be compared; the outline did not change in that time. \(last)"
            }
            return "Timed out after \(String(format: "%g", timeout))s: the outline changed \(changes) time(s) and was not seen "
                + "unchanged for \(String(format: "%g", quiet))s. \(last)"
        }
    }

    public var hint: String? {
        switch self {
        case .nothingToWaitFor, .invalidPattern, .invalidDuration:
            return nil
        case .timedOut(_, let absent, _, _, _, _, _):
            return absent
                ? "Nothing was sent to the device. Run `sim-use ui` to see what is still on screen."
                : "Nothing was sent to the device. Run `sim-use ui` to see the current screen and the names it shows."
        case .absenceUnproven:
            return "Nothing was sent to the device. Look at the screen with `sim-use screenshot`."
        case .notStable(_, _, _, let changes, _, _):
            return changes == 0
                ? "Nothing was sent to the device. Raise --timeout, or lower --quiet: the timeout must leave room for two reads that far apart."
                : "Nothing was sent to the device. Something in the outline keeps changing (a counter, a progress value, a list that still loads). Wait for a specific element instead, or raise --timeout."
        }
    }
}

/// The polling loop behind `wait`. It reads the screen through `fetch`
/// and takes the clock and the sleep as parameters, so tests run it on
/// a fake clock.
public enum WaitEngine {
    /// How a wait ended, with the last read. A caller that wants to show
    /// the screen after a wait, met or not, uses this form.
    public enum Outcome: Sendable {
        case met(WaitResult, last: WaitSnapshot)
        /// The condition did not hold at the deadline. `last` is the read
        /// the error describes.
        case notMet(WaitError, last: WaitSnapshot)
    }

    public static func run(
        _ request: WaitRequest,
        now: () -> TimeInterval,
        sleep: (TimeInterval) async throws -> Void,
        fetch: () async throws -> WaitSnapshot
    ) async throws -> WaitResult {
        switch try await observe(request, now: now, sleep: sleep, fetch: fetch) {
        case .met(let result, _): return result
        case .notMet(let error, _): throw error
        }
    }

    /// Like `run`, but a condition that is not met is a value, not an
    /// error. Invalid requests and failed reads still throw.
    public static func observe(
        _ request: WaitRequest,
        now: () -> TimeInterval,
        sleep: (TimeInterval) async throws -> Void,
        fetch: () async throws -> WaitSnapshot
    ) async throws -> Outcome {
        let selector = request.selector.flatMap { $0.isEmpty ? nil : $0 }
        guard selector != nil || request.stable else { throw WaitError.nothingToWaitFor }
        guard request.timeout.isFinite, request.timeout > 0 else { throw WaitError.invalidDuration(flag: "--timeout") }
        guard request.pollInterval.isFinite, request.pollInterval > 0 else { throw WaitError.invalidDuration(flag: "--poll-interval") }
        guard !request.stable || (request.quiet.isFinite && request.quiet > 0) else {
            throw WaitError.invalidDuration(flag: "--quiet")
        }

        var conditions: [String] = []
        if selector != nil { conditions.append(request.absent ? "absent" : "present") }
        if request.stable { conditions.append("stable") }

        let start = now()
        let deadline = start + request.timeout
        var reads = 0
        var changes = 0
        // The outline that is being watched for the quiet time, and when
        // it was first read. Nil while the selector does not hold.
        var quietSignature: WaitSnapshot.Signature?
        var quietSince: TimeInterval = 0

        while true {
            // Every read except the first starts before the deadline. A
            // read that is already running may finish after it.
            let snapshot = try await fetch()
            let readAt = now()
            reads += 1

            let matches = try selector?.matches(in: snapshot.entries) ?? []
            let selectorHolds = selector == nil || (request.absent ? matches.isEmpty && !snapshot.isIncomplete : !matches.isEmpty)

            if selectorHolds {
                // Every answer comes from this read, the last one.
                let element = request.absent ? nil : matches.first.map {
                    WaitResult.Element(role: $0.role, label: $0.label, frame: $0.frame)
                }
                func result() -> WaitResult {
                    WaitResult(
                        condition: conditions.joined(separator: "+"),
                        elapsed: readAt - start,
                        reads: reads,
                        element: element,
                        matchCount: selector == nil || request.absent ? nil : matches.count,
                        changes: request.stable ? changes : nil
                    )
                }
                guard request.stable else { return .met(result(), last: snapshot) }

                let signature = snapshot.signature
                if let watched = quietSignature, watched == signature {
                    if readAt - quietSince >= request.quiet, !snapshot.isPartial { return .met(result(), last: snapshot) }
                } else {
                    if quietSignature != nil { changes += 1 }
                    quietSignature = signature
                    quietSince = readAt
                }
            } else {
                // The selector stopped holding: the quiet time starts over
                // when it holds again.
                if quietSignature != nil { changes += 1 }
                quietSignature = nil
            }

            // Sleep to the next read: the poll interval, or sooner when
            // the quiet time ends first, and never past the deadline.
            var pause = request.pollInterval
            if quietSignature != nil {
                pause = min(pause, max(quietSince + request.quiet - now(), 0.01))
            }
            let remaining = deadline - now()
            if remaining > 0 {
                try await sleep(min(pause, remaining))
            }
            if now() >= deadline {
                if !selectorHolds, let selector {
                    guard !request.absent || !matches.isEmpty else {
                        return .notMet(WaitError.absenceUnproven(
                            selector: selector.summary, timeout: request.timeout, reads: reads), last: snapshot)
                    }
                    return .notMet(WaitError.timedOut(
                        selector: selector.summary, absent: request.absent, timeout: request.timeout,
                        reads: reads, appLabel: snapshot.appLabel, entryCount: snapshot.elementCount,
                        matchCount: matches.count
                    ), last: snapshot)
                }
                return .notMet(WaitError.notStable(
                    timeout: request.timeout, quiet: request.quiet, reads: reads, changes: changes,
                    appLabel: snapshot.appLabel, entryCount: snapshot.elementCount
                ), last: snapshot)
            }
        }
    }
}
