// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Finds the elements that a panel cuts off, which a tap cannot reach.
///
/// The tree has every row of a scrolled panel with its full frame. When the
/// panel does not reach the edge of the screen, as a sheet on an iPad, the rows
/// that it cuts off have a place on the screen, and a tap there arrives at
/// something else. iOS has two flat lists of the elements of an app: all of
/// them, and the visible ones. A row that is only in the first one gets a
/// hit-test at its centre, where a tap by reference touches it.
///
/// The visible list also has a row of which only a small part shows, so the
/// visible elements next to such a row get the same check.
@MainActor
enum CutOffElements {
    /// All elements of the app, in reading order.
    static let allElementsAttribute = 2095

    /// The time for the two lists grows with the number of elements: about 60 ms for 500, and 400 ms
    /// for 3,000. A tree with more leaves than this is not checked.
    static let maxLeaves = 500

    /// Each checked element costs up to two requests.
    static let limit = 200

    struct Element: Equatable {
        let frame: CGRect
        let label: String?
        let identifier: String?
    }

    struct HiddenBelow: Equatable {
        let frame: CGRect
        /// The visible element before it in reading order, when its frame is known.
        let previous: CGRect?
    }

    private enum Verdict { case reached, cutOff, notChecked, outside }

    static func leafCount(of nodes: [[String: Any]]) -> Int {
        nodes.reduce(0) { count, node in
            let children = node["children"] as? [[String: Any]] ?? []
            return count + (children.isEmpty ? 1 : leafCount(of: children))
        }
    }

    /// The indexes in `all` of the elements that do not get a touch at their centre.
    ///
    /// The checks start where visible and other elements meet in `all`, and stop at the first
    /// element outside `display`. So a long list costs no more than a short one. An element that
    /// touches `keyboard` is not checked.
    ///
    /// `hiddenBelow` gets each hidden element that comes after a visible one in `all` and is lower on the
    /// screen or below it. It only has frames that are read anyway, so this costs no request.
    static func find<ID: Hashable>(
        all: [ID], visible: Set<ID>, display: CGRect, keyboard: CGRect? = nil,
        roots: [[String: Any]] = [],
        frame: (ID) throws -> CGRect?,
        hitTest: (CGPoint) throws -> ID?,
        hiddenBelow: (HiddenBelow) -> Void = { _ in }
    ) throws -> [Int] {
        try Task.checkCancellation()
        var verdicts: [Int: Verdict] = [:]
        var frames: [Int: CGRect] = [:]

        /// Nil when `limit` is reached.
        func verdict(at index: Int) throws -> Verdict? {
            if let known = verdicts[index] { return known }
            guard verdicts.count < limit else { return nil }
            let new = try judge(index)
            verdicts[index] = new
            return new
        }

        func judge(_ index: Int, column: Column? = nil) throws -> Verdict {
            try Task.checkCancellation()
            guard let frame = try frame(all[index]), !frame.isEmpty else { return .outside }
            frames[index] = frame
            guard frame.intersects(display) else { return .outside }
            if let column, !column.contains(frame, at: index) { return .notChecked }
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            guard display.contains(centre), keyboard?.intersects(frame) != true else { return .notChecked }
            try Task.checkCancellation()
            return try hitTest(centre) == all[index] ? .reached : .cutOff
        }

        let isVisible = all.map(visible.contains)
        var tail: Column?
        for index in all.indices.dropLast() where isVisible[index] != isVisible[index + 1] {
            let (hidden, step) = isVisible[index] ? (index + 1, 1) : (index, -1)
            var next = hidden
            while all.indices.contains(next), !isVisible[next], let found = try verdict(at: next), found != .outside { next += step }
            guard let first = verdicts[hidden] else { continue }
            if step == 1, let frame = frames[hidden], frame.midY >= display.maxY {
                hiddenBelow(HiddenBelow(frame: frame, previous: frames[hidden - 1]))
            }
            guard first == .cutOff || first == .reached else { continue }
            next = hidden - step
            while all.indices.contains(next), isVisible[next], try verdict(at: next) == .cutOff { next -= step }
            if step == 1, let outer = frames[hidden], outer.midY < display.maxY,
               let inner = frames[hidden - 1], outer.midY >= inner.maxY {
                hiddenBelow(HiddenBelow(frame: outer, previous: inner))
            }

            guard step == -1, verdicts[next] == .reached,
                  let outer = frames[hidden], let inner = frames[hidden + 1],
                  let column = Column(start: hidden, outer: outer, inner: inner) else { continue }

            // In the same column, if the row farther inside the panel is
            // covered, treat the row just outside it as covered too.
            if first == .reached, next == hidden + 2, let clear = frames[next],
               column.contains(clear, at: next), hasBar(across: outer, covering: inner, in: roots) {
                verdicts[hidden] = .cutOff
            }
            if verdicts[hidden] == .cutOff, isVisible[next...].allSatisfy({ $0 }) {
                tail = column
            }
        }
        // The last row can be partly visible. There is no hidden row
        // after it to start a walk back into this column.
        let last = all.count - 1
        if let tail, verdicts[last] == nil, verdicts.count < limit {
            verdicts[last] = try judge(last, column: tail)
        }
        try Task.checkCancellation()
        return verdicts.filter { $0.value == .cutOff }.keys.sorted()
    }

    private struct Column {
        let start: Int
        let outer: CGRect
        let pitch: CGFloat

        init?(start: Int, outer: CGRect, inner: CGRect) {
            self.start = start
            self.outer = outer
            pitch = inner.minY - outer.minY
            guard pitch >= outer.height, contains(inner, at: start + 1) else { return nil }
        }

        func contains(_ frame: CGRect, at index: Int) -> Bool {
            abs(frame.minX - outer.minX) < 1 && abs(frame.width - outer.width) < 1
                && abs(frame.height - outer.height) < 1
                && abs(frame.minY - (outer.minY + CGFloat(index - start) * pitch)) < 1
        }
    }

    private static func hasBar(across outer: CGRect, covering inner: CGRect, in nodes: [[String: Any]]) -> Bool {
        for node in nodes {
            guard let children = node["children"] as? [[String: Any]], !children.isEmpty else { continue }
            if node["role"] as? String == "AXGroup", let bar = CollapsedChildrenRecovery.rect(of: node),
               bar.width > inner.width, bar.minY > outer.midY, bar.intersects(outer),
               bar.contains(CGPoint(x: inner.midX, y: inner.midY)) { return true }
            if hasBar(across: outer, covering: inner, in: children) { return true }
        }
        return false
    }

    /// The area of the software keyboard, with the row of suggestions above its keys. A suggestion
    /// can be below the button that shows more of them, and that is not a row that a panel cuts off.
    static func keyboardArea(in roots: [[String: Any]]) -> CGRect? {
        var letters: [CGRect] = []
        var others: [String: CGRect] = [:]
        func visit(_ node: [String: Any]) {
            if node["role"] as? String == "AXButton", let frame = CollapsedChildrenRecovery.rect(of: node), !frame.isEmpty {
                let id = text(node["AXUniqueId"]), label = text(node["AXLabel"])
                if label.count == 1, label.first?.isASCII == true, label.first?.isLetter == true {
                    letters.append(frame)
                } else if ["shift", "delete", "return", "more", "emoji", "dictation", "space"].contains(id.lowercased()) {
                    others[id.lowercased()] = frame
                }
            }
            for child in node["children"] as? [[String: Any]] ?? [] { visit(child) }
        }
        roots.forEach(visit)
        guard letters.count >= 10 || others.count >= 3 else { return nil }
        let keys = letters + others.values
        let area = keys.dropFirst().reduce(keys[0]) { $0.union($1) }
        let height = keys.map(\.height).max() ?? 0
        return CGRect(x: area.minX, y: area.minY - height, width: area.width, height: area.height + height)
    }

    /// `roots` without the leaves that match one of `elements`, and those leaves.
    ///
    /// When more leaves match than elements were found, such as two buttons on top of each other,
    /// one of them gets the touch. The tree does not say which one, so all of them stay.
    static func remove(_ elements: [Element], from roots: [[String: Any]]) -> (roots: [[String: Any]], removed: [[String: Any]]) {
        var leaves: [Element] = []
        func collect(_ node: [String: Any]) {
            let children = node["children"] as? [[String: Any]] ?? []
            if children.isEmpty, let leaf = element(of: node) { leaves.append(leaf) }
            children.forEach(collect)
        }
        roots.flatMap { $0["children"] as? [[String: Any]] ?? [] }.forEach(collect)
        let certain = elements.filter { element in
            leaves.count { isSame($0, element) } <= elements.count { isSame($0, element) }
        }

        var removed: [[String: Any]] = []
        func without(_ nodes: [[String: Any]]) -> [[String: Any]] {
            nodes.compactMap { node in
                guard let children = node["children"] as? [[String: Any]], !children.isEmpty else {
                    guard let leaf = element(of: node), certain.contains(where: { isSame($0, leaf) }) else { return node }
                    removed.append(node)
                    return nil
                }
                var node = node
                node["children"] = without(children)
                return node
            }
        }
        // The roots are apps.
        let result = roots.map { root in
            var root = root
            if let children = root["children"] as? [[String: Any]] { root["children"] = without(children) }
            return root
        }
        return (result, removed)
    }

    /// Takes the elements that `find` returns out of `roots`. When it fails, `roots` stay as they are.
    /// When the service does not answer, `AccessibilityRead` keeps that, and the read of the screen fails.
    static func leaveOut(
        of roots: [[String: Any]], udid: String, logger: SimUseLogger, find: () async throws -> [Element]
    ) async throws -> (roots: [[String: Any]], found: Int, removed: [[String: Any]]) {
        do {
            let elements = try await AccessibilityRead.requests(udid: udid, find)
            let remaining = remove(elements, from: roots)
            return (remaining.roots, elements.count, remaining.removed)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.info().log("Could not look for elements that are cut off, keeping the tree: \(error.localizedDescription)")
            return (roots, 0, [])
        }
    }

    static func advisory(count: Int) -> CommandAdvisory? {
        guard count > 0 else { return nil }
        let subject = count == 1 ? "1 element is" : "\(count) elements are"
        return CommandAdvisory(
            kind: .cutOffElements,
            message: "\(subject) outside the visible part of a panel or behind another element, and not listed. Scroll the panel to show more."
        )
    }

    private static func element(of node: [String: Any]) -> Element? {
        CollapsedChildrenRecovery.rect(of: node).map {
            Element(frame: $0, label: node["AXLabel"] as? String, identifier: node["AXUniqueId"] as? String)
        }
    }

    static func isSame(_ a: Element, _ b: Element) -> Bool {
        abs(a.frame.minX - b.frame.minX) < 1 && abs(a.frame.minY - b.frame.minY) < 1
            && abs(a.frame.width - b.frame.width) < 1 && abs(a.frame.height - b.frame.height) < 1
            && a.label ?? "" == b.label ?? "" && a.identifier ?? "" == b.identifier ?? ""
    }

    private static func text(_ value: Any?) -> String { value as? String ?? "" }
}
