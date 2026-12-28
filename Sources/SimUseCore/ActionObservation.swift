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
    public var seconds: Double
    public var reads: Int
    public let added: Int
    public let removed: Int
    public let changed: Int
    /// Change lines, as `ui` would print the elements. Empty when the
    /// text is withheld or the whole screen is given instead.
    public var lines: [String]
    /// The new screen as `ui` prints it, given instead of the lines when
    /// more changed than the line limit or another app is in front: the
    /// old screen is not repeated, and no second command is needed.
    public var screen: String? = nil
    /// True when the action entered text: the lines are withheld so that
    /// the typed text, or its echo on the screen, does not come back in
    /// the output.
    public let textWithheld: Bool
    /// Whether the `@N` of this observation can be used. False when the
    /// screen was not settled or emptied, the read failed, the text was
    /// withheld, or the alias cache could not be written. With change
    /// lines the numbers of the last read stay as they were and new
    /// elements have new ones; with `screen` all numbers are new.
    public var aliasesUsable: Bool
    public let elementCount: Int?
    /// Why the read after the action failed, for `unknown`, or did not end
    /// in time, for `not_settled`.
    public let readError: String?
    /// The read this observation was compared with, and the read it
    /// ended on. The second is set only when that read became the alias
    /// table, so it is the id `ui` would have reported for it.
    public var baselineSnapshotId: String? = nil
    public var snapshotId: String? = nil
    /// Set when another app is in front than at the last read, as
    /// `old -> new`.
    public var appChange: String? = nil
    /// True when a row alias `#N` names another element than at the last
    /// read: a row came, went or moved. `#N` is the place in the list, so
    /// it follows the screen; `@N` does not change.
    public var rowsRenumbered: Bool? = nil
    /// True when the screen lost most of the elements of the last read
    /// and showed nothing new until the limit: probably the screen between
    /// two screens, as when an app starts. The numbers are not offered.
    public var emptied: Bool? = nil
    /// True when the screen of a physical device has a web page: the reads
    /// show whether it moves, but not each of its elements, so they are not
    /// compared with the last read, and the numbers stay those of that read.
    public var incompleteWebPage: Bool? = nil

    public init(
        outcome: Outcome,
        seconds: Double,
        reads: Int,
        added: Int = 0,
        removed: Int = 0,
        changed: Int = 0,
        lines: [String] = [],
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
        self.textWithheld = textWithheld
        self.aliasesUsable = aliasesUsable
        self.elementCount = elementCount
        self.readError = readError
    }

    /// An element of the new page can be listed while the old page is still
    /// there, so waiting for it can end in a read of both pages.
    private static let waitAdvice = "On the same page, wait for the expected label: "
        + "`sim-use wait --label '<expected label>' --device <id> && sim-use ui --device <id>`. "
        + "For a page change, wait instead for a label found only on the old page to disappear: "
        + "`sim-use wait --label '<old label>' --absent --device <id> && sim-use ui --device <id>`."

    /// The screen without a word about its rest, for a launch that is not in front.
    var screenText: String {
        guard let screen, aliasesUsable else { return "Run `sim-use ui` to see the screen." }
        return "The screen now:\n" + screen.trimmingCharacters(in: .newlines)
    }

    /// The text an action prints after its own first line.
    public var text: String { text(advice: true) }

    /// The text below the first line of an action that can have an expected
    /// result. Nil when there is nothing to print.
    public static func text(_ settle: ActionObservation?, expect: ExpectationResult?) -> String? {
        guard let expect else { return settle?.text }
        var lines = expect.lines
        if let settle {
            if settle.outcome != .unknown {
                // The caller named the result, so there is no other one to wait for.
                lines.append(settle.text(advice: false))
            } else if expect.failure == nil {
                lines.append("The screen could not be read after that" + (settle.readError.map { " (\($0))" } ?? "")
                    + ". Run `sim-use ui` before the next action.")
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// `advice` adds how to wait for a result.
    private func text(advice: Bool) -> String {
        let waitAdvice = advice ? " " + Self.waitAdvice : ""
        let after = String(format: "%.2f", seconds)
        var out: [String] = []
        let counts = [added > 0 ? "+\(added)" : nil, removed > 0 ? "-\(removed)" : nil, changed > 0 ? "~\(changed)" : nil]
            .compactMap { $0 }.joined(separator: " ")
        switch outcome {
        case .changed:
            out.append("sent, changed: \(counts) compared with your last read, settled after \(after)s")
        case .noChange:
            // The screen itself is the answer of a launch, so it needs no advice.
            let explains = advice && (screen == nil || appChange != nil)
            out.append("sent, no change compared with your last read, settled after \(after)s"
                + (explains ? ". This does not prove that the action had no effect." + waitAdvice : advice ? "." : ""))
        case .noBaseline where incompleteWebPage == true:
            out.append("sent, settled after \(after)s. What changed is not known, because the screen has a web page. "
                + "Your earlier @N were not updated: run `sim-use ui` before you use one.")
        case .noBaseline:
            out.append("sent, settled after \(after)s with \(elementCount ?? 0) elements."
                + (screen == nil ? " There was no earlier read to compare with: run `sim-use ui` to see the screen." : ""))
        case .notSettled where readError != nil:
            out.append("sent, not known to be settled: after \(after)s \(readError ?? "")" + (advice ? "." : "") + waitAdvice)
        case .notSettled:
            out.append("sent, not settled: the screen was still changing after \(after)s"
                + (counts.isEmpty ? "" : " (\(counts) so far)")
                + (advice ? "." : "") + waitAdvice)
        case .unknown:
            out.append("sent, result unknown: the screen could not be read after the action"
                + (readError.map { " (\($0))" } ?? "")
                + ". Do not send the action again; run `sim-use ui` first.")
        }
        if textWithheld, outcome == .changed || outcome == .notSettled {
            out.append("The changed lines are not shown because the action entered text. Run `sim-use ui` to see the screen.")
        }
        if let appChange {
            out.append("Another app is in front now (\(appChange))" + (screen == nil ? ": run `sim-use ui` to read it." : "."))
        }
        if let screen {
            out.append("The screen now:")
            out.append(screen.trimmingCharacters(in: .newlines))
            if outcome == .noBaseline { return out.joined(separator: "\n") }
            out.append(appChange == nil
                ? "Your earlier @N still name the same elements; new elements have new numbers."
                : "Every @N above is new, and your earlier ones name nothing now.")
            return out.joined(separator: "\n")
        }
        out.append(contentsOf: lines)
        if emptied == true {
            out.append("Most of the screen is gone and nothing new is shown: it may still be loading." + waitAdvice)
        }
        if aliasesUsable {
            if outcome == .changed { out.append("Your earlier @N still name the same elements; new elements have new numbers.") }
            if rowsRenumbered == true {
                out.append("The rows of a list changed: #N count the rows of this screen, so an earlier #N can name another row. Use @N, or run `sim-use ui`.")
            }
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
        /// Give the whole screen, also when it did not change or there was
        /// no earlier read. Set for a launch: its answer is the first screen.
        public var wholeScreen: Bool

        public init(
            quiet: TimeInterval,
            timeout: TimeInterval = 3,
            pollInterval: TimeInterval = 0.25,
            idle: TimeInterval = 1,
            lineLimit: Int = 20,
            withholdText: Bool = false,
            wholeScreen: Bool = false
        ) {
            self.quiet = quiet
            self.timeout = timeout
            self.pollInterval = pollInterval
            self.idle = idle
            self.lineLimit = lineLimit
            self.withholdText = withholdText
            self.wholeScreen = wholeScreen
        }
    }

    /// `fetch` throws this when a read does not end before the limit. The
    /// action then ends as `notSettled` and not as a failed read.
    public struct TimeIsOver: LocalizedError {
        public init() {}
        public var errorDescription: String? { "the read of the screen had not ended" }
    }

    /// The observation, and the read to store as the new alias table when
    /// the observation's numbers can be used.
    public struct Result: Sendable {
        public var observation: ActionObservation
        public let settled: WaitSnapshot?
        /// The change lines without `@N` on new and changed elements, for
        /// when the numbers turn out not to be usable after all.
        var plainLines: [String] = []
        /// The `@N` of the last read to the `@N` that is printed. Nil when
        /// no numbers are offered.
        var numbers: [Int: Int]? = nil
        /// More changed than the line limit: the whole screen is given
        /// instead of the lines.
        var whole = false

        /// Takes the numbers back: no alias table stands behind them.
        mutating func withdrawNumbers() {
            observation.aliasesUsable = false
            observation.lines = plainLines
            observation.screen = nil
        }
    }

    /// Never throws: the action has been sent, so a failure here is a
    /// result (`unknown`) and must not make the command fail or repeat.
    /// `baseline` is the last read the agent made, fixed before the action;
    /// nil when there is none.
    /// `highest` is the highest `@N` given since the last `ui`; nil takes
    /// the highest of `baseline`.
    /// `fetch` gets true when it has to give a complete snapshot. A deep read
    /// costs much more than a normal one, so the other snapshots can be partial.
    /// With `expecting` the screen is watched until the expected result is
    /// there or its time is over, also after the screen came to rest.
    public static func observe(
        baseline: [OutlineDiff.Item]?,
        highest: Int? = nil,
        settings: Settings,
        expecting: ExpectationWatch? = nil,
        now: () -> TimeInterval,
        sleep: (TimeInterval) async throws -> Void,
        fetch: (_ complete: Bool) async throws -> WaitSnapshot
    ) async -> Result {
        await OperationStats.settle(end: { $0.observation.settleEnd }) {
            guard settings.wholeScreen, baseline == nil else {
                return await watch(baseline: baseline, highest: highest, settings: settings, expecting: expecting, now: now, sleep: sleep, fetch: fetch)
            }
            // Against an empty screen, every element is new and gets a number.
            var result = await watch(baseline: [], highest: highest, settings: settings, expecting: expecting, now: now, sleep: sleep, fetch: fetch)
            if [.changed, .noChange].contains(result.observation.outcome) { result.observation = result.observation.withoutBaseline }
            return result
        }
    }

    private static func watch(
        baseline: [OutlineDiff.Item]?,
        highest: Int?,
        settings: Settings,
        expecting: ExpectationWatch?,
        now: () -> TimeInterval,
        sleep: (TimeInterval) async throws -> Void,
        fetch: (_ complete: Bool) async throws -> WaitSnapshot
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
        // A snapshot must be complete to end the watch. The second read is
        // the last one when the screen does not move. After a movement,
        // two equal reads come before the next complete one.
        var previous: WaitSnapshot.Signature?
        var isAtRest = false
        func read() async throws -> WaitSnapshot {
            reads += 1
            let started = now() - start
            let snapshot = try await fetch(reads == 2 || isAtRest)
            isAtRest = snapshot.signature == previous
            previous = snapshot.signature
            try expecting?.note(snapshot, started: started, at: now() - start)
            return snapshot
        }
        var settled: Bool
        var last: WaitSnapshot
        /// When the screen came to rest, or the last read when it did not.
        var end: TimeInterval
        do {
            (settled, last) = Self.state(try await WaitEngine.observe(request, now: now, sleep: sleep, fetch: read))
            // Nothing moved during the quiet time and the screen is the
            // one of the last read: the answer may not have started yet.
            // Look once more when the idle time is over, and follow the
            // screen from there if it moved.
            let first = last
            let unchanged = (first.isIncomplete ? nil : baseline).map { OutlineDiff.between(old: $0, new: first.entries.map(OutlineDiff.Item.init)).isEmpty } ?? true
            let remaining = settings.idle - (now() - start)
            if settled, unchanged, remaining > 0 {
                try await sleep(remaining)
                let later = try await read()
                let left = settings.timeout - (now() - start)
                if later.signature == first.signature, !later.isPartial {
                    last = later
                } else if left <= 0 {
                    // It moved or its deep read did not succeed, and there is no time left to see it rest.
                    (settled, last) = (false, later)
                } else {
                    (settled, last) = Self.state(try await WaitEngine.observe(follow(left), now: now, sleep: sleep, fetch: read))
                }
            }
            // The screen rests, but it lost most of the last read and shows
            // nothing new: the screen between two screens, as when an app
            // starts. Watch until the next one comes or the limit is over.
            // The next one can be such a screen too, so judge it again.
            while settled, !last.isIncomplete, let baseline, Self.emptied(from: baseline, to: last) {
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
            end = now()
            // The expected result can come after the screen came to rest, or
            // while it does not rest. A follow is not longer than a normal
            // watch, so a screen that never rests does not hold the caller
            // after the result came.
            if let expecting {
                let limit = expecting.expectation.timeout
                while !expecting.isMet, limit - (now() - start) > 0 {
                    if settled {
                        try await sleep(min(settings.pollInterval, limit - (now() - start)))
                        // No read after the limit.
                        guard limit - (now() - start) > 0 else { break }
                        let later = try await read()
                        guard later.signature != last.signature || later.isPartial else {
                            last = later
                            // An element of a deep read does not count as a movement.
                            if expecting.isMet { end = now() }
                            continue
                        }
                        (settled, last) = (false, later)
                    }
                    let left = limit - (now() - start)
                    if left > 0 {
                        (settled, last) = Self.state(try await WaitEngine.observe(
                            follow(min(left, settings.timeout)), now: now, sleep: sleep, fetch: read))
                    }
                    end = now()
                }
                // A result at the end of its time still gets the time of a
                // normal watch to come to rest.
                if !settled, let metAt = expecting.metAt {
                    let left = settings.timeout - (now() - start - metAt)
                    if left > 0 {
                        (settled, last) = Self.state(try await WaitEngine.observe(follow(left), now: now, sleep: sleep, fetch: read))
                        end = now()
                    }
                }
            }
        } catch let error as TimeIsOver where expecting?.isMet != false {
            return Result(
                observation: ActionObservation(
                    outcome: .notSettled, seconds: now() - start, reads: reads, readError: error.errorDescription),
                settled: nil
            )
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
        let seconds = end - start

        guard let baseline, !last.isIncomplete else {
            var observation = ActionObservation(
                outcome: settled ? .noBaseline : .notSettled, seconds: seconds, reads: reads,
                aliasesUsable: false, elementCount: last.elementCount
            )
            // A screen that still moves was not read completely, web page or not.
            if settled, last.isIncomplete { observation.incompleteWebPage = true }
            return Result(
                observation: observation,
                // Without a baseline nothing is printed that carries a
                // number, so the caller's table stays as it is.
                settled: nil
            )
        }

        return compare(last, baseline: baseline, highest: highest, settled: settled,
                       seconds: seconds, reads: reads, settings: settings)
    }

    /// Multi-step actions compare their final read with the last published table.
    static func compare(
        _ last: WaitSnapshot, baseline: [OutlineDiff.Item], highest: Int?, settled: Bool,
        seconds: TimeInterval, reads: Int, settings: Settings
    ) -> Result {
        // A partial read cannot tell whether the elements of a deep read are gone.
        let diff = OutlineDiff.between(
            old: last.isPartial ? baseline.filter { !$0.isDeep } : baseline, new: last.entries.map(OutlineDiff.Item.init))
        let highest = highest ?? baseline.compactMap(\.alias).max() ?? 0
        let emptied = settled && Self.emptied(from: baseline, to: last)
        let usable = settled && !settings.withholdText && !emptied
        // More than the limit changed: the lines would repeat the old
        // screen, so the caller gives the new one instead.
        let whole = usable && (settings.wholeScreen || diff.changes.count > settings.lineLimit)
        // The elements that stayed keep their number, the new ones get
        // numbers above every number of the last read. When most of the
        // screen changed, an element at the place of an old one is another
        // element and not the old one with a new text.
        let kept = whole ? diff.kept.filter { !diff.keptByPlace.contains($0.key) } : diff.kept
        let numbers = usable ? Self.numbers(for: last.entries, above: highest, kept: kept) : nil
        let plainLines = settings.withholdText ? [] : diff.lines(limit: settings.lineLimit, newNumbers: false)
        var observation = ActionObservation(
            outcome: settled ? (diff.isEmpty ? .noChange : .changed) : .notSettled,
            seconds: seconds,
            reads: reads,
            added: diff.addedCount,
            removed: diff.removedCount,
            changed: diff.changedCount,
            // A screen that did not come to rest is on its way to another
            // one: its lines would describe the middle of that.
            lines: whole || !settled ? [] : (numbers.map { diff.numbered($0).lines(limit: settings.lineLimit) } ?? plainLines),
            textWithheld: settings.withholdText,
            aliasesUsable: usable,
            elementCount: last.entries.count
        )
        if emptied { observation.emptied = true }
        return Result(
            observation: observation, settled: usable ? last : nil,
            plainLines: settled ? plainLines : [], numbers: numbers, whole: whole
        )
    }

    /// The `@N` of a read to the `@N` an action prints for it. A number
    /// is never given to another element: an element in `kept` has its
    /// old number, every other one a number above `highest`, the highest
    /// number given since the last `ui`. So a number the agent remembers
    /// names the same element or none, until the next `ui` counts from 1
    /// again.
    static func numbers(for entries: [Outline.Entry], above highest: Int, kept: [Int: Int] = [:]) -> [Int: Int] {
        var next = highest + 1
        var numbers: [Int: Int] = [:]
        for entry in entries {
            if let old = kept[entry.aliases.at] {
                numbers[entry.aliases.at] = old
            } else {
                numbers[entry.aliases.at] = next
                next += 1
            }
        }
        return numbers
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
        /// On a physical device, which does not name the app.
        public let processID: Int?
        /// The row aliases of the last read by `@N`.
        public let rows: [Int: Outline.ListAlias]
        /// The highest `@N` given since the last `ui`.
        public let highest: Int
        /// The `--deep-read` of the last `ui`.
        public let deepRead: DeepReadMode?

        public init(
            items: [OutlineDiff.Item]?, snapshotId: String?, appPackage: String?, processID: Int? = nil,
            rows: [Int: Outline.ListAlias] = [:], highest: Int = 0, deepRead: DeepReadMode? = nil
        ) {
            self.items = items
            self.snapshotId = snapshotId
            self.appPackage = appPackage
            self.processID = processID
            self.rows = rows
            self.highest = highest
            self.deepRead = deepRead
        }

        public static func read(udid: String, home: URL = OutlineCache.homeDirectory) -> Baseline {
            guard let payload = try? OutlineCache.read(udid: udid, home: home) else {
                return Baseline(items: nil, snapshotId: nil, appPackage: nil)
            }
            return Baseline(
                items: payload.entries.map(OutlineDiff.Item.init),
                snapshotId: payload.snapshotId,
                appPackage: payload.appPackage,
                processID: payload.processID,
                rows: payload.rows,
                highest: max(payload.highestNumber ?? 0, payload.entries.map(\.aliases.at).max() ?? 0),
                deepRead: payload.deepRead
            )
        }
    }

    /// The last step, shared by both platforms: name the reads, and make
    /// the last read the alias table when its numbers are offered.
    /// `payload` is the cache form of the read the watch ended on, and
    /// `screen` its text as `ui` prints it.
    public static func conclude(
        _ result: Result,
        baseline: Baseline,
        payload: OutlineCache.Payload?,
        screen: String?,
        udid: String,
        home: URL = OutlineCache.homeDirectory
    ) -> ActionObservation {
        publish(result, baseline: baseline, payload: payload, screen: screen, udid: udid, home: home).observation
    }

    private static func appChange(from old: Baseline, to new: OutlineCache.Payload) -> String? {
        if let old = old.appPackage, let new = new.appPackage {
            return old.isEmpty || new.isEmpty || old == new ? nil : "\(old) -> \(new)"
        }
        guard old.appPackage == nil, new.appPackage == nil, let old = old.processID, let new = new.processID, old != new else { return nil }
        return "process \(old) -> process \(new)"
    }

    static func publish(
        _ result: Result, baseline: Baseline, payload: OutlineCache.Payload?, screen: String?, udid: String, home: URL
    ) -> (observation: ActionObservation, numbers: [Int: Int]?) {
        var result = result
        // A stable screen need not publish aliases, for example after typing.
        ProcessReminder.current?.observe(result.observation.settleEnd == .settled ? payload?.appPackage : nil)
        result.observation.baselineSnapshotId = baseline.snapshotId

        var whole = result.whole
        var numbers = result.numbers
        if let change = payload.flatMap({ Self.appChange(from: baseline, to: $0) }) {
            result.observation.appChange = change
            // Nothing of another app's screen is an element of the last
            // read: every number is new.
            whole = true
            numbers = result.settled.map { Self.numbers(for: $0.entries, above: baseline.highest) }
        }
        guard result.settled != nil, let payload else {
            if result.observation.appChange != nil { result.withdrawNumbers() }
            return (result.observation, nil)
        }
        // Without the text of the screen there is nothing to give in
        // place of the lines.
        guard !whole || screen != nil else {
            result.withdrawNumbers()
            return (result.observation, nil)
        }
        let table = payload.renumbered(numbers ?? [:], highest: baseline.highest)
        do {
            try OutlineCache.writePayload(table, udid: udid, home: home)
            result.observation.snapshotId = table.snapshotId
            if whole {
                result.observation.lines = []
                result.observation.screen = screen.map { Self.renumbered(screen: $0, numbers ?? [:]) }
            } else if table.rows != baseline.rows {
                result.observation.rowsRenumbered = true
            }
        } catch {
            // The numbers have no table behind them: take them back, and
            // drop the old table so that it is not used with the numbers
            // of this screen.
            OutlineCache.invalidate(udid: udid, home: home)
            result.withdrawNumbers()
        }
        return (result.observation, result.observation.aliasesUsable ? numbers : nil)
    }
}

extension ActionSettle {
    /// The text of a screen as `ui` prints it, under other numbers. An
    /// element line starts with its `@N` after the indent, so a `@N`
    /// inside a label is not touched.
    static func renumbered(screen: String, _ numbers: [Int: Int]) -> String {
        screen.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let body = line.drop { $0 == " " }
            guard body.first == "@" else { return String(line) }
            let digits = body.dropFirst().prefix { $0.isNumber }
            guard let old = Int(digits), let new = numbers[old] else { return String(line) }
            return line.prefix(line.count - body.count) + "@\(new)" + body.dropFirst(1 + digits.count)
        }.joined(separator: "\n")
    }
}

extension OutlineCache.Payload {
    /// The row aliases by `@N`.
    var rows: [Int: Outline.ListAlias] {
        Dictionary(entries.compactMap { entry in entry.aliases.list.map { (entry.aliases.at, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}

extension OutlineCache.Payload {
    /// The same read under the numbers an action printed. The row
    /// aliases stay those of the read: `#N` is the place in the list.
    func renumbered(_ numbers: [Int: Int], highest: Int) -> OutlineCache.Payload {
        OutlineCache.Payload(
            version: version, udid: udid, capturedAt: capturedAt, screen: screen,
            entries: entries.map { entry in
                Entry(
                    aliases: Outline.Aliases(at: numbers[entry.aliases.at] ?? entry.aliases.at, list: entry.aliases.list),
                    role: entry.role, label: entry.label, x: entry.x, y: entry.y, w: entry.w, h: entry.h,
                    uniqueId: entry.uniqueId, resourceId: entry.resourceId, sourceIndex: entry.sourceIndex,
                    states: entry.states, region: entry.region, valueDigest: entry.valueDigest, touch: entry.touch,
                    deep: entry.deep
                )
            },
            orientation: orientation, snapshotId: snapshotId, appPackage: appPackage, processID: processID,
            highestNumber: max(highest, numbers.values.max() ?? 0), deepRead: deepRead
        )
    }
}

private extension ActionObservation {
    /// The same observation without counts that no earlier read stands behind.
    var withoutBaseline: ActionObservation {
        var copy = ActionObservation(outcome: .noBaseline, seconds: seconds, reads: reads, aliasesUsable: aliasesUsable, elementCount: elementCount)
        copy.emptied = emptied
        return copy
    }

    var settleEnd: OperationStats.SettleEnd {
        switch outcome {
        case .changed, .noChange, .noBaseline: return .settled
        case .notSettled: return .limit
        case .unknown: return .failed
        }
    }
}
