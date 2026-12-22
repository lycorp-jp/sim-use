// SPDX-License-Identifier: Apache-2.0
import Foundation

/// What changed between two reads of the screen, in the terms of the
/// outline: elements that appeared, went away, or changed their text,
/// value, state or place. An action prints this instead of the whole
/// screen, so the agent sees the effect of its step in a few lines.
public struct OutlineDiff: Equatable, Sendable {
    /// One element, with only the fields a comparison needs. Built from
    /// an outline entry of a fresh read, or from the cached entries of the
    /// last `ui`.
    public struct Item: Equatable, Sendable {
        public let alias: Int?
        public let role: String
        public let label: String
        /// Nil for an element of the cached read, where only the
        /// fingerprint is kept.
        public let value: String?
        public let valueDigest: String?
        public let frame: Outline.Frame
        public let states: [String]
        public let uniqueId: String?
        public let resourceId: String?

        public init(
            alias: Int?,
            role: String,
            label: String,
            value: String?,
            frame: Outline.Frame,
            states: [String],
            uniqueId: String?,
            resourceId: String?,
            valueDigest: String? = nil
        ) {
            self.alias = alias
            self.role = role
            self.label = label
            self.value = value
            self.valueDigest = valueDigest ?? value.map(OutlineDiff.digest)
            self.frame = frame
            // iOS repeats the value as a `value="…"` tag. The value is
            // compared and printed on its own.
            self.states = states.filter { !$0.hasPrefix("value=") }
            self.uniqueId = uniqueId
            self.resourceId = resourceId
        }

        public init(_ entry: Outline.Entry) {
            self.init(
                alias: entry.aliases.at,
                role: entry.role,
                label: entry.label,
                value: entry.value,
                frame: entry.frame,
                states: entry.states,
                uniqueId: entry.uniqueId,
                resourceId: entry.resourceId
            )
        }

        /// An element of the last `ui`, from the alias cache. The cache
        /// keeps the centre and the size, and a fingerprint of the value.
        public init(_ entry: OutlineCache.Payload.Entry) {
            self.init(
                alias: entry.aliases.at,
                role: entry.role,
                label: entry.label,
                value: nil,
                frame: Outline.Frame(x: entry.x - entry.w / 2, y: entry.y - entry.h / 2, width: entry.w, height: entry.h),
                states: entry.states ?? [],
                uniqueId: entry.uniqueId,
                resourceId: entry.resourceId,
                valueDigest: entry.valueDigest
            )
        }

        /// Everything except the alias: two reads number the same element
        /// differently when something above it appeared.
        fileprivate func sameContent(as other: Item) -> Bool {
            role == other.role && label == other.label && valueDigest == other.valueDigest && frame == other.frame
                && states == other.states && uniqueId == other.uniqueId && resourceId == other.resourceId
        }

        fileprivate var identifier: String? { uniqueId ?? resourceId }
    }

    public enum Change: Equatable, Sendable {
        case added(Item)
        case removed(Item)
        /// The same element with a different label, value, state or frame.
        case changed(old: Item, new: Item)
    }

    /// In the order of the new screen: changed and added elements by
    /// their place there, then the removed ones in their old order.
    public let changes: [Change]
    public let unchangedCount: Int
    /// Elements that are still there under another `@N`, as runs with one
    /// offset. A number the agent remembers from before the action now
    /// names a different element, so these are part of the answer even
    /// when nothing else about the element changed.
    public let renumbered: [Renumbering]

    /// `@from.lowerBound … @from.upperBound` are now `@to.lowerBound …`.
    public struct Renumbering: Equatable, Sendable {
        public let from: ClosedRange<Int>
        public let to: ClosedRange<Int>

        public init(from: ClosedRange<Int>, to: ClosedRange<Int>) {
            self.from = from
            self.to = to
        }
    }

    public var isEmpty: Bool { changes.isEmpty }

    public var addedCount: Int { changes.filter { if case .added = $0 { return true }; return false }.count }
    public var removedCount: Int { changes.filter { if case .removed = $0 { return true }; return false }.count }
    public var changedCount: Int { changes.filter { if case .changed = $0 { return true }; return false }.count }

    public init(changes: [Change], unchangedCount: Int, renumbered: [Renumbering] = []) {
        self.changes = changes
        self.unchangedCount = unchangedCount
        self.renumbered = renumbered
    }

    /// Pairs the elements of two reads and reports the rest.
    ///
    /// An element is paired with its counterpart in four passes, each on
    /// what the earlier passes left: identical content; the same
    /// identifier and role; the same role and label, nearest first; the
    /// same role and frame. What is left on the old side was removed, and
    /// on the new side was added. Pairing by identifier comes before
    /// pairing by label so that a renamed button with a stable identifier
    /// is one change, not a removal and an addition.
    public static func between(old: [Item], new: [Item]) -> OutlineDiff {
        var oldLeft = Array(old.enumerated())
        var newLeft = Array(new.enumerated())
        // new index -> old item
        var pairs: [Int: Item] = [:]
        var unchanged = 0
        // (old alias, new alias) of every element that is on both screens.
        var aliasPairs: [(old: Int, new: Int)] = []

        func pair(_ matches: (Item, Item) -> Bool, countsAsUnchanged: Bool = false, nearest: Bool = false) {
            var remainingNew: [(offset: Int, element: Item)] = []
            for candidate in newLeft {
                let indexes = oldLeft.indices.filter { matches(oldLeft[$0].element, candidate.element) }
                guard !indexes.isEmpty else {
                    remainingNew.append(candidate)
                    continue
                }
                let chosen = nearest
                    ? indexes.min { distance(oldLeft[$0].element.frame, candidate.element.frame)
                        < distance(oldLeft[$1].element.frame, candidate.element.frame) }!
                    : indexes[0]
                if let oldAlias = oldLeft[chosen].element.alias, let newAlias = candidate.element.alias {
                    aliasPairs.append((old: oldAlias, new: newAlias))
                }
                if countsAsUnchanged {
                    unchanged += 1
                } else {
                    pairs[candidate.offset] = oldLeft[chosen].element
                }
                oldLeft.remove(at: chosen)
            }
            newLeft = remainingNew
        }

        pair({ $0.sameContent(as: $1) }, countsAsUnchanged: true)
        pair({ $0.identifier != nil && $0.identifier == $1.identifier && $0.role == $1.role })
        pair({ $0.role == $1.role && $0.label == $1.label && !$0.label.isEmpty }, nearest: true)
        pair({ $0.role == $1.role && $0.frame == $1.frame })

        let addedIndexes = Set(newLeft.map(\.offset))
        var changes: [Change] = []
        for (index, item) in new.enumerated() {
            if let oldItem = pairs[index] {
                changes.append(.changed(old: oldItem, new: item))
            } else if addedIndexes.contains(index) {
                changes.append(.added(item))
            }
        }
        changes.append(contentsOf: oldLeft.map { .removed($0.element) })
        return OutlineDiff(changes: changes, unchangedCount: unchanged, renumbered: runs(of: aliasPairs))
    }

    /// Joins moved numbers into runs: neighbours on the old side that moved
    /// by the same amount.
    private static func runs(of pairs: [(old: Int, new: Int)]) -> [Renumbering] {
        var result: [Renumbering] = []
        for pair in pairs.filter({ $0.old != $0.new }).sorted(by: { $0.old < $1.old }) {
            if let last = result.last,
               pair.old == last.from.upperBound + 1,
               pair.new == last.to.upperBound + 1 {
                result[result.count - 1] = Renumbering(
                    from: last.from.lowerBound...pair.old,
                    to: last.to.lowerBound...pair.new
                )
            } else {
                result.append(Renumbering(from: pair.old...pair.old, to: pair.new...pair.new))
            }
        }
        return result
    }

    /// One line per run, such as `@3..@9 are now @4..@10`.
    public var renumberingLines: [String] {
        renumbered.map { run in
            run.from.count == 1
                ? "@\(run.from.lowerBound) is now @\(run.to.lowerBound)"
                : "@\(run.from.lowerBound)..@\(run.from.upperBound) are now @\(run.to.lowerBound)..@\(run.to.upperBound)"
        }
    }

    /// A stable fingerprint of a value (FNV-1a, 64 bit), so that the alias
    /// cache can tell whether a value changed without holding it. It keeps
    /// the text off the disk; it is not a protection for short values that
    /// can be guessed.
    public static func digest(_ value: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    private static func distance(_ a: Outline.Frame, _ b: Outline.Frame) -> Int {
        let dx = (a.x + a.width / 2) - (b.x + b.width / 2)
        let dy = (a.y + a.height / 2) - (b.y + b.height / 2)
        return dx * dx + dy * dy
    }

    /// `+2 -1 ~3`, leaving out the parts that are zero.
    public var counts: String {
        var parts: [String] = []
        if addedCount > 0 { parts.append("+\(addedCount)") }
        if removedCount > 0 { parts.append("-\(removedCount)") }
        if changedCount > 0 { parts.append("~\(changedCount)") }
        return parts.joined(separator: " ")
    }

    /// The change lines, at most `limit` of them. When there are more, the
    /// last line says how many were left out.
    /// Without `newNumbers` the lines of new and changed elements carry
    /// no `@N`: the caller has no alias table behind them.
    public func lines(limit: Int = 30, newNumbers: Bool = true) -> [String] {
        var lines = changes.prefix(limit).map { Self.line($0, newNumbers: newNumbers) }
        if changes.count > limit {
            lines.append("… \(changes.count - limit) more changes not shown; run `sim-use ui` for the whole screen")
        }
        return lines
    }

    private static func line(_ change: Change, newNumbers: Bool) -> String {
        func describe(_ item: Item) -> String {
            newNumbers ? Self.describe(item) : "\(item.role)  \(quoted(item.label))"
        }
        switch change {
        case .added(let item):
            return "+ \(describe(item))  \(frame(item.frame))\(suffix(item))"
        case .removed(let item):
            // The old number: it is the only name the agent has for it.
            return "- \(item.alias.map { "was @\($0)  " } ?? "")\(item.role)  \(quoted(item.label))"
        case .changed(let old, let new):
            var parts: [String] = []
            if old.label != new.label { parts.append("\(quoted(old.label)) -> \(quoted(new.label))") }
            if old.valueDigest != new.valueDigest {
                // The cached read has no old value to show, only that it differs.
                parts.append(old.value == nil && old.valueDigest != nil
                    ? "value now \(quoted(new.value ?? ""))"
                    : "value \(quoted(old.value ?? "")) -> \(quoted(new.value ?? ""))")
            }
            if old.states != new.states {
                parts.append("\(old.states.isEmpty ? "(none)" : old.states.joined(separator: ",")) -> "
                    + "\(new.states.isEmpty ? "(none)" : new.states.joined(separator: ","))")
            }
            if old.frame != new.frame { parts.append("moved \(frame(old.frame)) -> \(frame(new.frame))") }
            if old.identifier != new.identifier { parts.append("id \(old.identifier ?? "(none)") -> \(new.identifier ?? "(none)")") }
            return "~ \(describe(new))  \(parts.joined(separator: ", "))"
        }
    }

    private static func describe(_ item: Item) -> String {
        let alias = item.alias.map { "@\($0)  " } ?? ""
        return "\(alias)\(item.role)  \(quoted(item.label))"
    }

    private static func suffix(_ item: Item) -> String {
        var parts: [String] = []
        if let id = item.identifier { parts.append("#\(id)") }
        if let value = item.value, !value.isEmpty { parts.append("value=\(quoted(value))") }
        parts.append(contentsOf: item.states)
        return parts.isEmpty ? "" : "  " + parts.joined(separator: "  ")
    }

    private static func frame(_ frame: Outline.Frame) -> String {
        "(\(frame.x),\(frame.y) \(frame.width)x\(frame.height))"
    }

    private static func quoted(_ text: String) -> String {
        "\"" + SelectorTextMatcher.collapseWhitespace(text)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
