// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

/// A list of rows, 40 points high, in a panel that shows a part of the screen.
@MainActor
private final class FakePanel {
    let display = CGRect(x: 0, y: 0, width: 400, height: 1000)
    var rows: [CGRect]
    /// The rows that the system calls visible.
    var visible: Set<Int> = []
    /// Where a hit-test finds a row.
    var open: ClosedRange<CGFloat>
    private(set) var reads = 0
    private(set) var hitTests = 0

    init(count: Int, firstY: CGFloat, open: ClosedRange<CGFloat>, visible: ClosedRange<Int>) {
        rows = (0..<count).map { CGRect(x: 0, y: firstY + CGFloat($0) * 40, width: 100, height: 40) }
        self.open = open
        self.visible = Set(visible)
    }

    func find() throws -> [Int] {
        try CutOffElements.find(
            all: Array(rows.indices), visible: visible, display: display,
            frame: { self.reads += 1; return self.rows[$0] },
            hitTest: { point in
                self.hitTests += 1
                return self.open.contains(point.y) ? self.rows.firstIndex { $0.contains(point) } : nil
            })
    }
}

@Suite("Cut off elements")
@MainActor
struct CutOffElementsTests {
    @Test("finds the rows below the panel, and stops outside the screen")
    func below() throws {
        let panel = FakePanel(count: 1000, firstY: 600, open: 600...800, visible: 0...4)
        #expect(try panel.find() == [5, 6, 7, 8, 9])
        #expect(panel.reads == 7)
        #expect(panel.hitTests == 6)
    }

    @Test("finds a visible row that something covers at its centre")
    func covered() throws {
        let panel = FakePanel(count: 10, firstY: 100, open: 230...1000, visible: 3...9)
        #expect(try panel.find() == [0, 1, 2])
        panel.open = 250...1000
        #expect(try panel.find() == [0, 1, 2, 3])
    }

    @Test("goes past a hidden row that answers itself to a covered one")
    func pastReached() throws {
        let panel = FakePanel(count: 6, firstY: 100, open: 200...1000, visible: 3...5)
        // Row 2 answers itself, and row 3 is behind a bar.
        let found = try CutOffElements.find(
            all: Array(panel.rows.indices), visible: panel.visible, display: panel.display,
            frame: { panel.rows[$0] },
            hitTest: { point in [0: nil, 1: nil, 2: 2, 3: 99, 4: 4, 5: 5][Int((point.y - 100) / 40)] ?? nil })
        #expect(found == [0, 1, 3])
    }

    @Test("a bar covers the next row inward even when the outer row answers its own hit-test")
    func acrossBar() throws {
        let panel = FakePanel(count: 5, firstY: 100, open: 200...1000, visible: 2...4)
        let bar: [String: Any] = [
            "role": "AXGroup", "children": [node("Cancel", y: 170)],
            "frame": ["x": 0.0, "y": 162.0, "width": 300.0, "height": 58.0],
        ]
        func clipped() throws -> [Int] {
            try CutOffElements.find(
                all: Array(panel.rows.indices), visible: panel.visible, display: panel.display, roots: [["children": [bar]]],
                frame: { panel.rows[$0] },
                hitTest: { point in
                    let row = Int((point.y - 100) / 40)
                    return row == 2 ? 99 : row
                })
        }
        #expect(try clipped() == [1, 2])
        panel.rows[1].origin.x = 150
        #expect(try clipped() == [2])
        panel.rows[1].origin.x = 0
        panel.rows[3].origin.y += 10
        #expect(try clipped() == [2])
    }

    @Test("a clipped column ending in a visible row costs at most one extra frame and hit-test")
    func lastRow() throws {
        let panel = FakePanel(count: 20, firstY: 100, open: 210...870, visible: 3...19)
        #expect(try panel.find() == [0, 1, 2, 19])
        #expect(panel.reads == 5)
        #expect(panel.hitTests == 5)
        panel.open = 210...890
        #expect(try panel.find() == [0, 1, 2])
        #expect(panel.reads == 10)
        #expect(panel.hitTests == 10)
        panel.rows[19].origin.x = 150
        panel.open = 210...870
        #expect(try panel.find() == [0, 1, 2])
        #expect(panel.reads == 15)
        #expect(panel.hitTests == 14)
    }

    @Test("the last row stays within the request budget and skips the keyboard")
    func lastRowGuards() throws {
        func check(count: Int, keyboard: CGRect? = nil) throws -> (frames: Int, hits: Int) {
            var frames = 0
            var hits = 0
            let display = CGRect(x: 0, y: 0, width: 400, height: count * 40)
            let clipped = try CutOffElements.find(
                all: Array(0..<count), visible: [count - 2, count - 1], display: display, keyboard: keyboard,
                frame: { frames += 1; return CGRect(x: 0, y: $0 * 40, width: 100, height: 40) },
                hitTest: { point in
                    hits += 1
                    return Int(point.y / 40) == count - 2 ? count - 2 : nil
                })
            #expect(clipped == Array(0..<(count - 2)))
            return (frames, hits)
        }
        let full = try check(count: CutOffElements.limit + 1)
        #expect(full.frames == CutOffElements.limit)
        #expect(full.hits == CutOffElements.limit)
        let keyboard = try check(count: 5, keyboard: CGRect(x: 0, y: 160, width: 400, height: 40))
        #expect(keyboard.frames == 5)
        #expect(keyboard.hits == 4)
    }

    @Test("goes on through covered visible rows that another walk already checked")
    func coveredFromBothSides() throws {
        // Row 1 is hidden, and rows 1, 2 and 3 are behind row 0.
        var probed: [Int] = []
        let panel = FakePanel(count: 5, firstY: 100, open: 0...1000, visible: 0...4)
        let found = try CutOffElements.find(
            all: Array(0..<5), visible: [0, 2, 3, 4], display: panel.display, frame: { panel.rows[$0] },
            hitTest: { point in
                let row = Int((point.y - 100) / 40)
                probed.append(row)
                return row == 4 ? 4 : 0
            })
        #expect(found == [1, 2, 3])
        #expect(probed.sorted() == [0, 1, 2, 3, 4])
    }

    @Test("keeps a row that shows only a part, when its centre gets the touch")
    func partlyShown() throws {
        let panel = FakePanel(count: 5, firstY: 100, open: 0...1000, visible: 0...3)
        #expect(try panel.find() == [])
    }

    @Test("asks nothing more when all elements are visible, or none")
    func noSuspects() throws {
        let panel = FakePanel(count: 20, firstY: 100, open: 0...1000, visible: 0...19)
        #expect(try panel.find() == [])
        panel.visible = []
        #expect(try panel.find() == [])
        #expect(panel.reads == 0 && panel.hitTests == 0)
    }

    @Test("does not test a row whose centre is outside the screen")
    func centreOutside() throws {
        let panel = FakePanel(count: 5, firstY: 850, open: 0...900, visible: 0...2)
        panel.rows[3] = CGRect(x: 0, y: 990, width: 100, height: 40)
        #expect(try panel.find() == [])
        #expect(panel.hitTests == 0)
    }

    @Test("leaves the suggestions above the keyboard alone")
    func keyboard() throws {
        func key(_ label: String, _ frame: CGRect, id: String = "") -> [String: Any] {
            ["role": "AXButton", "AXLabel": label, "AXUniqueId": id,
             "frame": ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height] as [String: Any]]
        }
        let letters = "qwertyuiop".enumerated().map { key(String($1), CGRect(x: $0 * 40, y: 700, width: 40, height: 60)) }
        let area = try #require(CutOffElements.keyboardArea(in: [["role": "AXApplication", "children": letters]]))
        #expect(area == CGRect(x: 0, y: 640, width: 400, height: 120))
        #expect(CutOffElements.keyboardArea(in: Array(letters.dropLast())) == nil)
        let few = ["shift", "delete", "Return"].enumerated().map { key("", CGRect(x: $0 * 40, y: 700, width: 40, height: 60), id: $1) }
        #expect(CutOffElements.keyboardArea(in: few) != nil)

        let found = try CutOffElements.find(
            all: [0, 1], visible: [0], display: CGRect(x: 0, y: 0, width: 400, height: 1000), keyboard: area,
            frame: { CGRect(x: $0 * 60, y: 645, width: 60, height: 50) }, hitTest: { _ in nil })
        #expect(found.isEmpty)
    }

    @Test("a cancelled read stops")
    func cancelled() async {
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            // All rows are visible, so nothing is left to check.
            _ = try FakePanel(count: 10, firstY: 0, open: 0...1000, visible: 0...9).find()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("a cancellation during the last hit-test is not lost")
    func cancelledAtTheEnd() async {
        let task = Task { @MainActor in
            _ = try CutOffElements.find(
                all: [0, 1], visible: [0], display: CGRect(x: 0, y: 0, width: 400, height: 1000),
                frame: { CGRect(x: 0, y: $0 * 40, width: 100, height: 40) },
                hitTest: { point in
                    if point.y < 40 { withUnsafeCurrentTask { $0?.cancel() } }
                    return point.y < 40 ? 0 : nil
                })
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    private func node(_ label: String, y: Double, id: String? = nil, children: [[String: Any]] = []) -> [String: Any] {
        var node: [String: Any] = [
            "AXLabel": label, "frame": ["x": 0.0, "y": y, "width": 100.0, "height": 40.0], "children": children,
        ]
        node["AXUniqueId"] = id
        return node
    }

    private func element(_ label: String, y: Double, id: String? = nil) -> CutOffElements.Element {
        .init(frame: CGRect(x: 0, y: y, width: 100, height: 40), label: label, identifier: id)
    }

    @Test("removes only the leaf with the same frame, label and identifier")
    func remove() throws {
        let roots = [node("App", y: 0, children: [
            node("Group", y: 40, children: [node("A", y: 40, id: "a"), node("B", y: 40, id: "b"), node("A", y: 80, id: "a")]),
        ])]
        let result = CutOffElements.remove([element("A", y: 40, id: "a"), element("Group", y: 40), element("App", y: 0)], from: roots)
        #expect(result.removed.count == 1)
        let group = try #require((result.roots[0]["children"] as? [[String: Any]])?.first)
        #expect((group["children"] as? [[String: Any]])?.compactMap { $0["AXUniqueId"] as? String } == ["b", "a"])
    }

    @Test("keeps leaves that it cannot tell apart, unless all of them are cut off")
    func ambiguous() {
        let roots = [node("App", y: 0, children: [node("Back", y: 40), node("Back", y: 40)])]
        #expect(CutOffElements.remove([element("Back", y: 40)], from: roots).removed.isEmpty)
        #expect(CutOffElements.remove([element("Back", y: 40), element("Back", y: 40)], from: roots).removed.count == 2)
    }

    @Test("a search that fails keeps the tree")
    func failedSearch() async throws {
        struct Failure: Error {}
        let result = try await AccessibilityRead.run {
            try await CutOffElements.leaveOut(of: [node("App", y: 0, children: [node("A", y: 40)])], logger: SimUseLogger()) {
                try await AccessibilityRead.requests(udid: "U") { throw Failure() }
            }
        }
        #expect(CutOffElements.leafCount(of: result.roots) == 1)
        #expect(result.removed.isEmpty)
    }

    @Test("a search without an answer fails the read")
    func searchWithoutAnswer() async {
        await #expect(throws: AccessibilityNoAnswerError(udid: "U", detail: "No answer.")) {
            try await AccessibilityRead.run {
                _ = try await CutOffElements.leaveOut(of: [node("App", y: 0, children: [node("A", y: 40)])], logger: SimUseLogger()) {
                    try await AccessibilityRead.requests(udid: "U") { throw CLIError(errorDescription: "No answer.") }
                }
            }
        }
    }

    @Test("counts the elements without children")
    func leafCount() {
        #expect(CutOffElements.leafCount(of: [node("App", y: 0, children: [node("A", y: 0), node("Group", y: 0, children: [node("B", y: 0)])])]) == 2)
    }

    @Test("the note gives the number of elements")
    func advisory() {
        #expect(CutOffElements.advisory(count: 0) == nil)
        #expect(CutOffElements.advisory(count: 1)?.message.hasPrefix("1 element is outside") == true)
        #expect(CutOffElements.advisory(count: 6)?.message.hasPrefix("6 elements are outside") == true)
    }
}
