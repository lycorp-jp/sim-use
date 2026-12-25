// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Finds the elements behind another control, such as a row that scrolled behind a floating bar.
///
/// `CutOffElements` starts where the two lists of the system differ. A row behind a bar is in both,
/// so this check starts from the frames of the tree: a tap on an element goes to a point that is
/// also in another control. The tree does not say which one is in front, so a hit-test decides.
/// Without such an overlap there is no request.
@MainActor
enum CoveredElements {
    typealias Element = CutOffElements.Element

    struct Suspect: Equatable {
        let element: Element
        let point: CGPoint
        /// The controls that can be in front.
        let covers: [Element]
    }

    /// Each suspect costs up to two requests. The ones after the limit stay in the outline.
    /// A button of a row can have the row as a cover, and is almost always in front of it. So the
    /// elements that are completely inside their cover come last.
    static let limit = 8

    /// `found` are the elements that are already known to be out of reach.
    static func suspects(
        in roots: [[String: Any]], except found: [Element] = [], display: CGRect, keyboard: CGRect? = nil
    ) -> [Suspect] {
        var leaves: [Node] = []
        var controls: [Node] = []
        func collect(_ json: [String: Any], position: [Int], frames: [CGRect]) {
            guard let node = Node(json, position: position, frames: frames) else { return }
            let children = json["children"] as? [[String: Any]] ?? []
            if children.isEmpty, node.isListed { leaves.append(node) }
            if node.isControl { controls.append(node) }
            for (index, child) in children.enumerated() {
                collect(child, position: position + [index], frames: node.frames)
            }
        }
        for (index, root) in roots.enumerated() { collect(root, position: [index], frames: []) }

        var partly: [Suspect] = []
        var inside: [Suspect] = []
        for leaf in leaves {
            guard display.contains(leaf.touchPoint), !leaf.isKeyboardPart, keyboard?.contains(leaf.element.frame) != true,
                  !found.contains(where: { CutOffElements.isSame($0, leaf.element) }) else { continue }
            let covers = controls.filter { $0.canCover(leaf) }.map(\.element)
            guard !covers.isEmpty else { continue }
            let suspect = Suspect(element: leaf.element, point: leaf.touchPoint, covers: covers)
            if covers.contains(where: { !$0.frame.contains(leaf.element.frame) }) { partly.append(suspect) } else { inside.append(suspect) }
        }
        return Array((partly + inside).prefix(limit))
    }

    /// The suspects that do not get their touch, because one of their covers gets it.
    static func confirm(_ suspects: [Suspect], hitTest: (CGPoint) throws -> Element?) throws -> [Element] {
        try suspects.filter { suspect in
            try Task.checkCancellation()
            guard let hit = try hitTest(suspect.point) else { return false }
            return suspect.covers.contains { CutOffElements.isSame($0, hit) }
        }.map(\.element)
    }

    @MainActor
    private struct Node {
        let element: Element
        let type: String
        let traits: [String]
        let name: String
        let isListed: Bool
        let touchPoint: CGPoint
        /// The child indexes from the root to this element.
        let position: [Int]
        /// The frames of the ancestors and of this element, one for each part of `position`.
        let frames: [CGRect]

        init?(_ json: [String: Any], position: [Int], frames: [CGRect]) {
            guard let frame = CollapsedChildrenRecovery.rect(of: json) else { return nil }
            element = Element(frame: frame, label: json["AXLabel"] as? String, identifier: json["AXUniqueId"] as? String)
            type = json["type"] as? String ?? ""
            traits = json["traits"] as? [String] ?? []
            let texts = ["AXLabel", "AXValue", "AXUniqueId"].compactMap { json[$0] as? String }.filter { !$0.isEmpty }
            name = texts.first ?? ""
            isListed = !frame.isEmpty && (AccessibilityElement.actionableTypes.contains(type) || !texts.isEmpty)
            let activation = (json["activation_point"] as? [String: Any]).flatMap { point -> CGPoint? in
                guard let x = (point["x"] as? NSNumber)?.doubleValue, let y = (point["y"] as? NSNumber)?.doubleValue,
                      (x, y) != (0, 0), frame.contains(CGPoint(x: x, y: y)) else { return nil }
                return CGPoint(x: x, y: y)
            }
            touchPoint = activation ?? CGPoint(x: frame.midX, y: frame.midY)
            self.position = position
            self.frames = frames + [frame]
        }

        var isControl: Bool { AccessibilityElement.actionableTypes.contains(type) }
        var isSuggestion: Bool { traits.contains("AutoCorrectCandidate") }
        /// The keys and suggestions of the software keyboard overlap each other.
        var isKeyboardPart: Bool { isSuggestion || traits.contains("KeyboardKey") }

        func canCover(_ target: Node) -> Bool {
            // The text of a button can be next to the button in the tree.
            guard element.frame.contains(target.touchPoint), name.isEmpty || name != target.name else { return false }
            let shared = zip(position, target.position).prefix { $0 == $1 }.count
            // The target itself, or an ancestor of it.
            guard shared < position.count else { return false }
            // The whole group that this control is in counts, because one tab can be inside a large
            // cell while its tab bar is not. A group inside the target is a part of it.
            guard !target.element.frame.insetBy(dx: -0.5, dy: -0.5).contains(frames[shared]) else { return false }
            // "More suggestions" has no trait, and the last suggestion can go on behind it.
            let isInSuggestionRow = target.type == "Button"
                && abs(element.frame.midY - target.element.frame.midY) < element.frame.height / 4
            return !(isSuggestion && isInSuggestionRow)
        }
    }
}
