// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Checks a numbered target against a private observation without rebinding aliases.
package struct AliasVerification {
    typealias Snapshot = OutlineCache.Payload
    package typealias Entry = OutlineCache.Payload.Entry

    package struct Failure: LocalizedError, HintProviding {
        package var hint: String? { "Run `sim-use ui` again on this device. Do not reuse the previous coordinates." }

        let reason: String
        let candidates: [Entry]

        package init(_ reason: String, candidates: [Entry] = []) {
            self.reason = reason
            self.candidates = candidates
        }

        package var errorDescription: String? {
            let examples = candidates.prefix(4).map {
                "\($0.role) \(String($0.label.prefix(48)).debugDescription) at (\($0.x),\($0.y))"
            }
            let details = examples.isEmpty ? "" : " Candidates: " + examples.joined(separator: "; ") + "."
            return "Cannot verify numbered target: \(reason).\(details) Run `sim-use ui` again and choose the intended control."
        }
    }

    private let target: Entry
    private let cached: Snapshot
    private let uniqueKey: KeyPath<Entry, String?>?
    private let peers: [Entry]

    /// The caller touches the activation point of the target, not its centre.
    private let touchesActivationPoint: Bool

    package init(target: Entry, cached: OutlineCache.Payload, touchesActivationPoint: Bool = false) {
        self.target = target
        self.cached = cached
        self.touchesActivationPoint = touchesActivationPoint
        self.peers = cached.entries.filter { $0.role == target.role && $0.label == target.label }
        self.uniqueKey = [\Entry.uniqueId, \Entry.resourceId].first { key in
            guard let id = target[keyPath: key], !id.isEmpty else { return false }
            return cached.entries.filter { $0[keyPath: key] == id }.count == 1
        }
    }

    /// Whether only a deep read can check the target: it is an element that
    /// only such a read finds, or one of them has its name or its identifier.
    package static func needsDeepRead(for target: Entry, in cached: OutlineCache.Payload) -> Bool {
        cached.entries.contains { entry in
            entry.deep == true && (entry == target || entry.role == target.role && entry.label == target.label
                || entry.uniqueId != nil && entry.uniqueId == target.uniqueId)
        }
    }

    package var shouldProbe: Bool {
        // A point probe proves the centre only, and a point read has no
        // activation point. An off-centre touch that the cache holds can be
        // outside the element by now (a row that became narrower with the same
        // centre), so that target takes the full read and its fresh point.
        if touchesActivationPoint, target.touch != nil { return false }
        return cached.snapshotId != nil && (uniqueKey != nil || (peers.count == 1 && !target.label.isEmpty))
    }

    private func sameApp(_ live: Snapshot) -> Bool {
        guard cached.udid == live.udid else { return false }
        if let app = cached.appPackage, !app.isEmpty {
            return live.appPackage == app
        }
        guard let pid = cached.processID, pid > 0 else { return false }
        return pid == live.processID
    }

    package func matchesPoint(_ live: OutlineCache.Payload) -> Bool {
        guard shouldProbe, sameApp(live), live.entries.count == 1,
              let hit = live.entries.first, hit.role == target.role, hit.label == target.label,
              hit.x == target.x, hit.y == target.y else { return false }
        if let uniqueKey { return hit[keyPath: uniqueKey] == target[keyPath: uniqueKey] }
        return sameIDs(hit, target)
    }

    package func resolve(in live: OutlineCache.Payload) throws -> Entry {
        guard cached.snapshotId != nil else { throw Failure("the cached read predates target verification") }
        guard sameApp(live) else { throw Failure("foreground app changed or unavailable") }
        let matches = live.entries.filter { $0.role == target.role && $0.label == target.label }
        if let uniqueKey {
            let identified = live.entries.filter { $0[keyPath: uniqueKey] == target[keyPath: uniqueKey] }
            guard identified.count == 1, identified[0].role == target.role else {
                throw Failure("identifier missing, reused or ambiguous", candidates: identified.isEmpty ? matches : identified)
            }
            // Layout IDs can be reused for a different action on the next screen.
            guard identified[0].label == target.label else {
                throw Failure("the control with this identifier changed its name", candidates: identified)
            }
            return identified[0]
        }

        if peers.count == 1, !target.label.isEmpty, matches.count == 1, sameIDs(target, matches[0]) {
            return matches[0]
        }

        guard !matches.isEmpty else { throw Failure("control disappeared") }
        // AX may itself return siblings in screen order after a swap.
        // Trust a repeated target only when the surrounding outline also
        // stayed still. Include traversal indices to catch a hidden reorder.
        if cached.screen == live.screen, peers.count == matches.count,
           target.sourceIndex != nil,
           cached.entries.elementsEqual(live.entries, by: sameContent) {
            return target
        }
        let reason = peers.count > 1
            ? "screen changed since the last read and the target was one of \(peers.count) same-name controls"
            : "control changed or ambiguous"
        throw Failure(reason, candidates: matches)
    }

    private func sameContent(_ a: Entry, _ b: Entry) -> Bool {
        if unnumbered(a) == unnumbered(b) { return true }
        // Simulator status time changes every minute and can grow a digit.
        return a.aliases.list == b.aliases.list && a.region == b.region && a.y == b.y && a.y < 50
            && a.role == "StaticText" && b.role == a.role
            && a.uniqueId == nil && b.uniqueId == nil
            && [a, b].allSatisfy { $0.label.range(of: #"^\d{1,2}:\d{2}$"#, options: .regularExpression) != nil }
    }

    /// The entry without its `@N`. After an action the cache has the
    /// numbers that were printed, which are not the positions a fresh
    /// read counts; the order, the row alias, the traversal index and the
    /// content are still compared.
    private func unnumbered(_ entry: Entry) -> Entry {
        Entry(
            aliases: Outline.Aliases(at: 0, list: entry.aliases.list),
            role: entry.role, label: entry.label, x: entry.x, y: entry.y, w: entry.w, h: entry.h,
            uniqueId: entry.uniqueId, resourceId: entry.resourceId, sourceIndex: entry.sourceIndex,
            states: entry.states, region: entry.region, valueDigest: entry.valueDigest, touch: entry.touch
        )
    }

    private func sameIDs(_ a: Entry, _ b: Entry) -> Bool {
        a.uniqueId == b.uniqueId && a.resourceId == b.resourceId
    }
}
