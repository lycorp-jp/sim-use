// SPDX-License-Identifier: Apache-2.0
import FBSimulatorControl
import Foundation

/// Finds the elements that an app gives only to a test client.
///
/// An app answers a test client with a deeper tree than other clients: map
/// markers, segments, links in a text, buttons in a group. The deeper tree
/// also has the elements below a sheet or an alert, so a hit-test must find
/// each new element, or an element of its own branch, before it is added.
@MainActor
enum DeepRead {
    /// Requests that `body` makes come from a test client. While the app answers
    /// one, a hit-test can return a covered element, so no other read may run.
    static func asTestClient<T>(_ body: () async throws -> T) async rethrows -> T {
        try await AccessibilityClientType.$current.withValue(AccessibilityClientType.test) { try await body() }
    }

    struct Node {
        let index: Int
        let parent: Int?
        let raw: [String: Any]
        let frame: CGRect?
        let role: String
        let label: String
        let identifier: String
        /// The nearest control that has this element in the deeper tree.
        var owner: [String: Any]?

        /// One tree has the text of a read-only text view in the label, and the other one in the value.
        var text: String {
            role == "AXStaticText" && label.isEmpty ? raw["AXValue"] as? String ?? "" : label
        }

        var isContainer: Bool { ["AXGroup", "AXScrollArea", "AXApplication", "AXWindow", "AXSheet"].contains(role) }
        var isInteractive: Bool {
            ["AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXTextField", "AXTextArea", "AXSlider", "AXPopUpButton",
             "AXSwitch", "AXMenuItem", "AXSecureTextField", "AXCell"].contains(role)
        }
        /// A container name is not a target. The normal tree has each real slider, so a
        /// slider that only the test client gets is a scroll bar.
        var isNoise: Bool { isContainer || (role == "AXSlider" && identifier.isEmpty) }
        var isNamed: Bool { !label.isEmpty || (isInteractive && !identifier.isEmpty) }
    }

    struct Outcome {
        /// Leaf elements that only the deeper tree has and that a hit-test confirmed.
        var added: [Node] = []
        var probes = 0
        /// The two trees are not of the same moment, so they cannot be put together.
        var screenChanged = false
    }

    static func flatten(_ roots: [[String: Any]]) -> [Node] {
        var nodes: [Node] = []
        func visit(_ raw: [String: Any], _ parent: Int?) {
            let index = nodes.count
            let frame = CollapsedChildrenRecovery.rect(of: raw).flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
            nodes.append(Node(
                index: index, parent: parent, raw: raw, frame: frame, role: raw["role"] as? String ?? "",
                label: raw["AXLabel"] as? String ?? "", identifier: raw["AXUniqueId"] as? String ?? ""
            ))
            for child in raw["children"] as? [[String: Any]] ?? [] { visit(child, index) }
        }
        roots.forEach { visit($0, nil) }
        return nodes
    }

    static func isSame(_ a: Node, _ b: Node) -> Bool {
        guard let left = a.frame, let right = b.frame else { return false }
        if a.role == "AXStaticText", b.role == a.role, !a.text.isEmpty, a.text == b.text, overlap(left, right) > 0.5 { return true }
        guard a.label == b.label else { return false }
        if a.role == b.role, overlap(left, right) > 0.5 { return true }
        // A row and the control in it can both report the name of the row.
        if a.role == b.role, !a.identifier.isEmpty, a.identifier == b.identifier,
           left.insetBy(dx: -1, dy: -1).contains(right) || right.insetBy(dx: -1, dy: -1).contains(left) { return true }
        // One tree can call the same control a button and the other a cell.
        return !a.label.isEmpty && overlap(left, right) > 0.8
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let shared = a.intersection(b)
        guard !shared.isNull else { return 0 }
        let area = shared.width * shared.height
        return area / (a.width * a.height + b.width * b.height - area)
    }

    /// Finds the elements of `extra` to add to `base`. Both are trees as they were read.
    static func confirm(
        base: [[String: Any]],
        extra: [[String: Any]],
        display: CGRect,
        maxProbes: Int,
        probe: CollapsedChildrenRecovery.PointProbe,
        nestedProbe: CollapsedChildrenRecovery.PointProbe
    ) async -> Outcome {
        let known = flatten(base), nodes = flatten(extra)
        var outcome = Outcome()
        guard moved(from: known, to: nodes) == 0, isSameScreen(known, nodes, isDeeper: true, display: display) else {
            outcome.screenChanged = true
            return outcome
        }

        func ancestors(_ node: Node) -> [Node] {
            Array(sequence(first: node) { $0.parent.map { nodes[$0] } }.dropFirst())
        }
        var parents = Set<Int>()  // Controls that contain other controls.
        for node in nodes where node.isInteractive {
            parents.formUnion(ancestors(node).map(\.index))
        }
        var openContainers: [String: Bool] = [:]

        /// A sheet that does not dim the screen has a container of the size of the
        /// screen. The hit-test stops at the container, but touches go through it.
        /// Its dimming view is there and does not take the hit; when the sheet does
        /// dim the screen, the dimming view itself is the hit.
        func isOpenContainer(_ hit: Node, at point: CGPoint) async -> Bool {
            guard hit.role == "AXGroup", hit.label.isEmpty, let frame = hit.frame, frame.contains(display),
                  let key = CollapsedChildrenRecovery.identityKey(for: hit.raw) else { return false }
            if let answer = openContainers[key] { return answer }
            outcome.probes += 1
            let children = (try? await nestedProbe(point))?["children"] as? [[String: Any]] ?? []
            let answer = children.contains { child in
                (child["children"] as? [[String: Any]] ?? []).isEmpty
                    && CollapsedChildrenRecovery.rect(of: child)?.contains(display) == true
            }
            openContainers[key] = answer
            return answer
        }

        /// Whether a touch at the centre of `node` reaches it.
        func isReached(_ node: Node, _ hit: Node, at point: CGPoint) async -> Bool {
            if isSame(hit, node) { return true }
            // The hit is a part of the node, or the control that the node is a part of.
            if nodes.contains(where: { isSame($0, hit) && ancestors($0).contains { $0.index == node.index } }) { return true }
            if ancestors(node).contains(where: { !$0.isContainer && isSame($0, hit) }) { return true }
            return await isOpenContainer(hit, at: point)
        }

        var rejected: [Node] = []
        for node in nodes where node.role != "AXApplication" && node.isNamed && !node.isNoise {
            guard let frame = node.frame, !(known + outcome.added).contains(where: { isSame($0, node) }) else { continue }
            // A control without a name that only holds other controls is not a target.
            if node.label.isEmpty, parents.contains(node.index) { continue }
            // The text and the image of a control repeat the control.
            if !node.isInteractive, ancestors(node).contains(where: { parent in
                parent.isInteractive && (known + outcome.added).contains { isSame($0, parent) }
            }) { continue }
            // A covered control covers its parts, and the same control can be in the tree two times.
            if rejected.contains(where: { past in
                isSame(past, node) || ancestors(node).contains { $0.index == past.index }
            }) { continue }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            guard display.contains(center), outcome.probes < maxProbes else { continue }
            outcome.probes += 1
            if let raw = try? await probe(center), let hit = flatten([raw]).first, await isReached(node, hit, at: center) {
                var node = node
                node.owner = ancestors(node).first(where: \.isInteractive)?.raw
                outcome.added.append(node)
            } else {
                rejected.append(node)
            }
        }
        return outcome
    }

    /// Compares two reads of the normal tree, one before and one after the
    /// deeper tree. A sheet can come between and leave the old screen in it.
    static func hasScreenChanged(
        adding added: [Node], from old: [[String: Any]], to new: [[String: Any]], display: CGRect
    ) -> Bool {
        let before = flatten(old), after = flatten(new)
        // A sheet can also come after the hit-tests and keep the old screen in the tree.
        let new = after.filter { node in node.role != "AXApplication" && !before.contains { isSame($0, node) } }
        let isCovered = new.contains { node in
            node.role == "AXSheet" || added.contains { target in
                target.frame.map { node.frame?.contains(CGPoint(x: $0.midX, y: $0.midY)) == true } == true
            }
        }
        // The first tree did not have the elements to add, because only a test client gets them.
        return isCovered || !isSameScreen(before, after, isDeeper: false, display: display) || moved(from: before, to: after) > 0
            || added.contains { node in after.contains { isSame($0, node) } }
    }

    /// Puts each new element below its owner. A hit-test of another client than a test client can
    /// return the owner, and the checks for covered elements must see that the owner is not another
    /// control in front. When the tree does not have exactly one such control, the element goes below
    /// the root and not below another control, because the checks then trust that control too.
    static func append(_ added: [Node], to tree: [[String: Any]]) -> [[String: Any]] {
        let known = flatten(tree)
        guard !tree.isEmpty else { return tree }
        var result = tree
        for node in added where !known.contains(where: { isSame($0, node) }) {
            var raw = node.raw
            raw["children"] = [[String: Any]]()
            raw["synthesized"] = true
            raw["deep"] = true
            // The owner can be one of the new elements. It comes before its parts in `added`.
            let owner = node.owner.flatMap { flatten([$0]).first }
            let parents = owner.map { owner in flatten(result).filter { $0.isInteractive && canBeOwner($0, owner) } } ?? []
            result = insert(raw, below: parents.count == 1 ? parents[0].index : 0, in: result)
        }
        return result
    }

    /// Two controls with the same name can overlap, and only the identifier tells them apart.
    private static func canBeOwner(_ node: Node, _ owner: Node) -> Bool {
        isSame(node, owner)
            && (node.identifier.isEmpty || owner.identifier.isEmpty || node.identifier == owner.identifier)
    }

    /// `parent` is the index of an element in `flatten(tree)`.
    private static func insert(_ new: [String: Any], below parent: Int, in tree: [[String: Any]]) -> [[String: Any]] {
        var index = -1
        func visit(_ node: [String: Any]) -> [String: Any] {
            index += 1
            let isParent = index == parent
            var node = node
            let children = (node["children"] as? [[String: Any]])?.map(visit)
            if isParent { node["children"] = (children ?? []) + [new] } else if let children { node["children"] = children }
            return node
        }
        return tree.map(visit)
    }

    /// The test client gets almost all elements of the normal tree. When most of
    /// them are not in the deeper tree, another screen came between the two reads,
    /// and the hit-tests would then add elements of that screen to the old one.
    static func isSameScreen(_ old: [Node], _ new: [Node], isDeeper: Bool, display: CGRect) -> Bool {
        if let a = old.first?.raw["pid"] as? NSNumber, let b = new.first?.raw["pid"] as? NSNumber, a != b { return false }
        let own = old.filter { node in
            !node.label.isEmpty && !node.isContainer && node.frame.map { display.intersects($0) } == true
        }
        let shared = own.count { node in new.contains { isSame($0, node) || (isDeeper && isRow($0, ofSwitch: node)) } }
        return shared * 2 >= own.count
    }

    /// On iOS 26.5, the deeper tree can have the row of a switch and not the switch. The row has the
    /// identifier of the switch. After a scroll, or on another screen, it is not around the switch.
    /// The normal tree always has the switch.
    private static func isRow(_ row: Node, ofSwitch node: Node) -> Bool {
        guard row.role == "AXGroup", ["AXCheckBox", "AXSwitch"].contains(node.role), !node.identifier.isEmpty,
              row.identifier == node.identifier, let outer = row.frame, let inner = node.frame else { return false }
        return outer.contains(inner) && abs(outer.midX - inner.midX) <= 2 && abs(outer.midY - inner.midY) <= 2
    }

    /// How many elements have one place in each tree, and not the same one.
    static func moved(from old: [Node], to new: [Node]) -> Int {
        func unique(_ nodes: [Node]) -> [String: Node] {
            let named = nodes.filter { $0.frame != nil && !$0.label.isEmpty && !$0.isContainer }
            return Dictionary(grouping: named) { "\($0.role)|\($0.label)|\($0.identifier)" }
                .compactMapValues { $0.count == 1 ? $0[0] : nil }
        }
        let places = unique(new)
        return unique(old).count { key, node in
            guard let other = places[key], let a = node.frame, let b = other.frame, !isSame(node, other) else { return false }
            return abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
        }
    }
}
