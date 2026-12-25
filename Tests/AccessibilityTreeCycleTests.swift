// SPDX-License-Identifier: Apache-2.0
import FBSimulatorControl
import Foundation
import Testing

/// The walk itself is in idb (`patches/idb/tree-cycles.patch`), where these
/// tests cannot reach it. `DescribeUITests` reads a real screen with a cycle.
@Suite("Accessibility tree cycles")
struct AccessibilityTreeCycleTests {
    private final class Node {
        let name: String
        var children: [Node] = []
        init(_ name: String) { self.name = name }
    }

    /// Stops at a depth that no tree here has, so a missed cycle fails and does not hang.
    private func names(_ node: Node, path: FBAXTreePath = FBAXTreePath(), depth: Int = 0) -> [String] {
        guard depth < 20 else { return ["endless"] }
        let path = path.adding(node)
        return [node.name] + node.children.filter { !path.contains($0) }.flatMap { names($0, path: path, depth: depth + 1) }
    }

    @Test("an element that is its own child is read one time")
    func ownChild() {
        let root = Node("root"), island = Node("island"), clock = Node("clock")
        root.children = [island, clock]
        island.children = [island]
        #expect(names(root) == ["root", "island", "clock"])
    }

    @Test("a longer cycle ends, and the other children stay")
    func longerCycle() {
        let root = Node("root"), a = Node("a"), b = Node("b"), c = Node("c")
        root.children = [a]
        a.children = [b]
        b.children = [a, root, c]
        #expect(names(root) == ["root", "a", "b", "c"])
    }

    @Test("an element with two parents is not a cycle")
    func twoParents() {
        let root = Node("root"), a = Node("a"), b = Node("b"), shared = Node("shared")
        root.children = [a, b]
        a.children = [shared]
        b.children = [shared]
        #expect(names(root) == ["root", "a", "shared", "b", "shared"])
    }
}
