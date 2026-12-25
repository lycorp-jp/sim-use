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
    static func find<ID: Hashable>(
        all: [ID], visible: Set<ID>, display: CGRect, keyboard: CGRect? = nil,
        frame: (ID) throws -> CGRect?,
        hitTest: (CGPoint) throws -> ID?
    ) throws -> [Int] {
        var verdicts: [Int: Verdict] = [:]

        func judge(_ index: Int) throws -> Verdict {
            try Task.checkCancellation()
            guard let frame = try frame(all[index]), !frame.isEmpty, frame.intersects(display) else { return .outside }
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            guard display.contains(centre), keyboard?.intersects(frame) != true else { return .notChecked }
            return try hitTest(centre) == all[index] ? .reached : .cutOff
        }

        /// Checks the elements from `start` on, until `isLast` is true for one of them.
        func walk(from start: Int, step: Int, until isLast: (Int, Verdict) -> Bool) throws {
            var index = start
            while all.indices.contains(index), verdicts[index] == nil, verdicts.count < limit {
                let verdict = try judge(index)
                verdicts[index] = verdict
                if isLast(index, verdict) { return }
                index += step
            }
        }

        let isVisible = all.map(visible.contains)
        for index in all.indices.dropLast() where isVisible[index] != isVisible[index + 1] {
            let (hidden, step) = isVisible[index] ? (index + 1, 1) : (index, -1)
            try walk(from: hidden, step: step) { index, verdict in isVisible[index] || verdict == .outside }
            guard let verdict = verdicts[hidden], verdict == .cutOff || verdict == .reached else { continue }
            try walk(from: hidden - step, step: -step) { _, verdict in verdict != .cutOff }
        }
        return verdicts.filter { $0.value == .cutOff }.keys.sorted()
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

    /// `roots` without the nodes that match one of `elements`, and the number of those nodes.
    static func remove(_ elements: [Element], from roots: [[String: Any]]) -> (roots: [[String: Any]], count: Int) {
        var count = 0
        func without(_ nodes: [[String: Any]]) -> [[String: Any]] {
            nodes.compactMap { node in
                guard let children = node["children"] as? [[String: Any]], !children.isEmpty else {
                    guard elements.contains(where: { isSame($0, node) }) else { return node }
                    count += 1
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
        return (result, count)
    }

    static func advisory(count: Int) -> CommandAdvisory? {
        guard count > 0 else { return nil }
        let subject = count == 1 ? "1 element is" : "\(count) elements are"
        return CommandAdvisory(
            kind: .cutOffElements,
            message: "\(subject) outside the visible part of a panel or behind another element, and not listed. Scroll the panel to show more."
        )
    }

    private static func isSame(_ element: Element, _ node: [String: Any]) -> Bool {
        guard let frame = CollapsedChildrenRecovery.rect(of: node) else { return false }
        return abs(frame.minX - element.frame.minX) < 1 && abs(frame.minY - element.frame.minY) < 1
            && abs(frame.width - element.frame.width) < 1 && abs(frame.height - element.frame.height) < 1
            && text(node["AXLabel"]) == text(element.label) && text(node["AXUniqueId"]) == text(element.identifier)
    }

    private static func text(_ value: Any?) -> String { value as? String ?? "" }
}
