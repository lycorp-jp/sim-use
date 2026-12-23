// SPDX-License-Identifier: Apache-2.0
import Foundation

/// What an action reports about the screen after it was sent: whether the
/// screen came to rest, and what differs from the last read the agent
/// made. The comparison is with that last read, not with the instant
/// before the action.
public struct ActionObservation: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        /// The screen came to rest and differs from the last read.
        case changed
        /// The screen came to rest and equals the last read. The action
        /// may still have had an effect that the outline does not show.
        case noChange = "no_change"
        /// The screen came to rest, but there was no earlier read to
        /// compare it with.
        case noBaseline = "no_baseline"
        /// The outline was still changing at the limit.
        case notSettled = "not_settled"
        /// The action was sent, and reading the screen afterwards failed.
        case unknown
    }

    public let outcome: Outcome
    /// Seconds from the end of the action to the last read.
    public let seconds: Double
    public let reads: Int
    public let added: Int
    public let removed: Int
    public let changed: Int
    /// Change lines, as `ui` would print the elements. Empty when the
    /// text is withheld.
    public var lines: [String]
    /// Runs of `@N` that now name another element, as text. Empty when
    /// the new numbers are not offered.
    public var renumbered: [String]
    /// True when the action entered text: the lines are withheld so that
    /// the typed text, or its echo on the screen, does not come back in
    /// the output.
    public let textWithheld: Bool
    /// Whether the `@N` of this observation can be used. False when the
    /// screen was not settled, the read failed, the lines were cut or
    /// withheld, or the alias cache could not be written.
    public var aliasesUsable: Bool
    public let elementCount: Int?
    /// Why the read after the action failed, for `unknown`.
    public let readError: String?
    /// The read this observation was compared with, and the read it
    /// ended on. The second is set only when that read became the alias
    /// table, so it is the id `ui` would have reported for it.
    public var baselineSnapshotId: String? = nil
    public var snapshotId: String? = nil
    /// Set when another app is in front than at the last read, as
    /// `old -> new`. The numbers are then not offered.
    public var appChange: String? = nil
    /// True when the screen lost most of the elements of the last read
    /// and showed nothing new until the limit: probably the screen between
    /// two screens, as when an app starts. The numbers are not offered.
    public var emptied: Bool? = nil

    public init(
        outcome: Outcome,
        seconds: Double,
        reads: Int,
        added: Int = 0,
        removed: Int = 0,
        changed: Int = 0,
        lines: [String] = [],
        renumbered: [String] = [],
        textWithheld: Bool = false,
        aliasesUsable: Bool = false,
        elementCount: Int? = nil,
        readError: String? = nil
    ) {
        self.outcome = outcome
        self.seconds = seconds
        self.reads = reads
        self.added = added
        self.removed = removed
        self.changed = changed
        self.lines = lines
        self.renumbered = renumbered
        self.textWithheld = textWithheld
        self.aliasesUsable = aliasesUsable
        self.elementCount = elementCount
        self.readError = readError
    }

    /// The text an action prints after its own first line.
    public var text: String {
        let after = String(format: "%.2f", seconds)
        var out: [String] = []
        let counts = [added > 0 ? "+\(added)" : nil, removed > 0 ? "-\(removed)" : nil, changed > 0 ? "~\(changed)" : nil]
            .compactMap { $0 }.joined(separator: " ")
        switch outcome {
        case .changed:
            out.append("sent, changed: \(counts.isEmpty ? "numbers only" : counts) compared with your last read, settled after \(after)s")
        case .noChange:
            out.append("sent, no change compared with your last read, settled after \(after)s. "
                + "This does not prove that the action had no effect; if you expect a result, wait for it with `sim-use wait`.")
        case .noBaseline:
            out.append("sent, settled after \(after)s with \(elementCount ?? 0) elements. "
                + "There was no earlier read to compare with: run `sim-use ui` to see the screen.")
        case .notSettled:
            out.append("sent, not settled: the screen was still changing after \(after)s"
                + (counts.isEmpty ? "" : " (\(counts) so far)")
                + ". Wait for the element you expect with `sim-use wait`, then run `sim-use ui`.")
        case .unknown:
            out.append("sent, result unknown: the screen could not be read after the action"
                + (readError.map { " (\($0))" } ?? "")
                + ". Do not send the action again; run `sim-use ui` first.")
        }
        if textWithheld, outcome == .changed || outcome == .notSettled {
            out.append("The changed lines are not shown because the action entered text. Run `sim-use ui` to see the screen.")
        }
        out.append(contentsOf: lines)
        if emptied == true {
            out.append("Most of the screen is gone and nothing new is shown: it may still be loading. "
                + "Wait for the element you expect with `sim-use wait`, then run `sim-use ui`.")
        }
        if let appChange {
            out.append("Another app is in front now (\(appChange)): run `sim-use ui` to read it.")
        }
        if !renumbered.isEmpty, aliasesUsable {
            out.append("renumbered: " + renumbered.joined(separator: "; "))
        }
        if aliasesUsable {
            if outcome == .changed { out.append("The @N above and in your next commands refer to this screen.") }
        } else if outcome != .noChange && outcome != .unknown && outcome != .noBaseline {
            out.append("Your earlier @N may no longer be right: run `sim-use ui` before you use one.")
        }
        return out.joined(separator: "\n")
    }
}

/// Watches the screen after an action and compares it with the last read.
public enum ActionSettle {
    public struct Settings: Sendable {
        public var quiet: TimeInterval
        public var timeout: TimeInterval
        public var pollInterval: TimeInterval
        /// How long a screen that shows no change is watched before the
        /// action is reported as without a visible effect. An app can
        /// take longer than the quiet time to start its answer; a change
        /// that was seen needs only the quiet time after it.
        public var idle: TimeInterval
        public var lineLimit: Int
        /// Set for actions that enter text.
        public var withholdText: Bool

        public init(
            quiet: TimeInterval,
            timeout: TimeInterval = 3,
            pollInterval: TimeInterval = 0.25,
            idle: TimeInterval = 1,
            lineLimit: Int = 30,
            withholdText: Bool = false
        ) {
            self.quiet = quiet
            self.timeout = timeout
            self.pollInterval = pollInterval
            self.idle = idle
            self.lineLimit = lineLimit
            self.withholdText = withholdText
        }
    }

    /// The observation, and the read to store as the new alias table when
    /// the observation's numbers can be used.
    public struct Result: Sendable {
        public var observation: ActionObservation
        public let settled: WaitSnapshot?
        /// The change lines without the new `@N`, for when the numbers
        /// turn out not to be usable after all.
        var plainLines: [String] = []

        /// Takes the new numbers back: no alias table stands behind them.
        mutating func withdrawNumbers() {
            observation.aliasesUsable = false
            observation.lines = plainLines
            observation.renumbered = []
        }
    }

    /// Never throws: the action has been sent, so a failure here is a
    /// result (`unknown`) and must not make the command fail or repeat.
    /// `baseline` is the last read the agent made, fixed before the action;
    /// nil when there is none.
    public static func observe(
        baseline: [OutlineDiff.Item]?,
        settings: Settings,
        now: () -> TimeInterval,
        sleep: (TimeInterval) async throws -> Void,
        fetch: () async throws -> WaitSnapshot
    ) async -> Result {
        let start = now()
        let request = WaitRequest(
            selector: nil, absent: false, stable: true,
            quiet: settings.quiet, timeout: settings.timeout, pollInterval: settings.pollInterval
        )
        func follow(_ left: TimeInterval) -> WaitRequest {
            WaitRequest(
                selector: nil, absent: false, stable: true,
                quiet: settings.quiet, timeout: left, pollInterval: settings.pollInterval
            )
        }
        // Every read is counted here, over all rounds of watching.
        var reads = 0
        func read() async throws -> WaitSnapshot {
            reads += 1
            return try await fetch()
        }
        var settled: Bool
        var last: WaitSnapshot
        do {
            (settled, last) = Self.state(try await WaitEngine.observe(request, now: now, sleep: sleep, fetch: read))
            // Nothing moved during the quiet time and the screen is the
            // one of the last read: the answer may not have started yet.
            // Look once more when the idle time is over, and follow the
            // screen from there if it moved.
            let first = last
            let unchanged = baseline.map { OutlineDiff.between(old: $0, new: first.entries.map(OutlineDiff.Item.init)).isEmpty } ?? true
            let remaining = settings.idle - (now() - start)
            if settled, unchanged, remaining > 0 {
                try await sleep(remaining)
                let later = try await read()
                let left = settings.timeout - (now() - start)
                if later.signature == first.signature {
                    last = later
                } else if left <= 0 {
                    // It moved, and there is no time left to see it rest.
                    (settled, last) = (false, later)
                } else {
                    (settled, last) = Self.state(try await WaitEngine.observe(follow(left), now: now, sleep: sleep, fetch: read))
                }
            }
            // The screen rests, but it lost most of the last read and shows
            // nothing new: the screen between two screens, as when an app
            // starts. Watch until the next one comes or the limit is over.
            // The next one can be such a screen too, so judge it again.
            while settled, let baseline, Self.emptied(from: baseline, to: last) {
                let hollow = last
                var moved = false
                while !moved {
                    let left = settings.timeout - (now() - start)
                    guard left > 0 else { break }
                    try await sleep(min(settings.pollInterval, left))
                    // No read after the limit.
                    guard settings.timeout - (now() - start) > 0 else { break }
                    let later = try await read()
                    guard later.signature != hollow.signature else { continue }
                    moved = true
                    let rest = settings.timeout - (now() - start)
                    if rest <= 0 {
                        (settled, last) = (false, later)
                    } else {
                        (settled, last) = Self.state(try await WaitEngine.observe(follow(rest), now: now, sleep: sleep, fetch: read))
                    }
                }
                guard moved else { break }
            }
        } catch {
            // Also a read that fails after a first quiet screen: what the
            // screen shows now is not known.
            return Result(
                observation: ActionObservation(
                    outcome: .unknown, seconds: now() - start, reads: reads,
                    readError: (error as? LocalizedError)?.errorDescription ?? "\(error)"
                ),
                settled: nil
            )
        }
        let seconds = now() - start

        guard let baseline else {
            return Result(
                observation: ActionObservation(
                    outcome: settled ? .noBaseline : .notSettled, seconds: seconds, reads: reads,
                    aliasesUsable: false, elementCount: last.entries.count
                ),
                // Without a baseline nothing is printed that carries a
                // number, so the caller's table stays as it is.
                settled: nil
            )
        }

        let diff = OutlineDiff.between(old: baseline, new: last.entries.map(OutlineDiff.Item.init))
        let hasChanges = !diff.isEmpty || !diff.renumbered.isEmpty
        let cut = diff.changes.count > settings.lineLimit
        let emptied = settled && Self.emptied(from: baseline, to: last)
        let usable = settled && !settings.withholdText && !cut && !emptied
        let plainLines = settings.withholdText ? [] : diff.lines(limit: settings.lineLimit, newNumbers: false)
        var observation = ActionObservation(
            outcome: settled ? (hasChanges ? .changed : .noChange) : .notSettled,
            seconds: seconds,
            reads: reads,
            added: diff.addedCount,
            removed: diff.removedCount,
            changed: diff.changedCount,
            lines: settings.withholdText ? [] : (usable ? diff.lines(limit: settings.lineLimit) : plainLines),
            renumbered: usable ? diff.renumberingLines : [],
            textWithheld: settings.withholdText,
            aliasesUsable: usable,
            elementCount: last.entries.count
        )
        if emptied { observation.emptied = true }
        return Result(observation: observation, settled: usable ? last : nil, plainLines: plainLines)
    }

    /// More than half of the last read is gone, and nothing came or
    /// changed. A popup that takes more than half of the read with it
    /// when it closes looks the same: it costs the time until the limit
    /// and the numbers, never a wrong result.
    private static func emptied(from baseline: [OutlineDiff.Item], to snapshot: WaitSnapshot) -> Bool {
        let diff = OutlineDiff.between(old: baseline, new: snapshot.entries.map(OutlineDiff.Item.init))
        return diff.addedCount == 0 && diff.changedCount == 0 && diff.removedCount * 2 > baseline.count
    }

    private static func state(_ outcome: WaitEngine.Outcome) -> (settled: Bool, last: WaitSnapshot) {
        switch outcome {
        case .met(_, let snapshot): return (true, snapshot)
        case .notMet(_, let snapshot): return (false, snapshot)
        }
    }
}

extension ActionSettle {
    /// The caller's last read, taken from the alias cache before the
    /// action is sent. It does not move while the screen is watched.
    public struct Baseline: Sendable {
        public let items: [OutlineDiff.Item]?
        public let snapshotId: String?
        public let appPackage: String?

        public static func read(udid: String, home: URL = OutlineCache.homeDirectory) -> Baseline {
            guard let payload = try? OutlineCache.read(udid: udid, home: home) else {
                return Baseline(items: nil, snapshotId: nil, appPackage: nil)
            }
            return Baseline(
                items: payload.entries.map(OutlineDiff.Item.init),
                snapshotId: payload.snapshotId,
                appPackage: payload.appPackage
            )
        }
    }

    /// The last step, shared by both platforms: name the reads, and make
    /// the last read the alias table when its numbers are offered.
    /// `payload` is the cache form of the read the watch ended on.
    public static func conclude(
        _ result: Result,
        baseline: Baseline,
        payload: OutlineCache.Payload?,
        udid: String,
        home: URL = OutlineCache.homeDirectory
    ) -> ActionObservation {
        var result = result
        result.observation.baselineSnapshotId = baseline.snapshotId

        if let old = baseline.appPackage, let new = payload?.appPackage, !old.isEmpty, !new.isEmpty, old != new {
            result.observation.appChange = "\(old) -> \(new)"
            result.withdrawNumbers()
            return result.observation
        }
        guard result.settled != nil, let payload else { return result.observation }
        do {
            try OutlineCache.writePayload(payload, udid: udid, home: home)
            result.observation.snapshotId = payload.snapshotId
        } catch {
            // The numbers have no table behind them: take them back, and
            // drop the old table so that it is not used with the numbers
            // of this screen.
            OutlineCache.invalidate(udid: udid, home: home)
            result.withdrawNumbers()
        }
        return result.observation
    }
}
