// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
@testable import SimUseCore
import CoreGraphics
import Foundation
import Testing

/// `ui` says that a list goes on below the screen (docs/ai/065).
@Suite("More below on an iOS Simulator")
@MainActor
struct IOSSimMoreBelowTests {
    private func node(
        _ type: String, _ label: String, _ frame: (Double, Double, Double, Double), traits: [String] = [], children: [[String: Any]] = []
    ) -> [String: Any] {
        ["type": type, "AXLabel": label, "traits": traits, "children": children,
         "frame": ["x": frame.0, "y": frame.1, "width": frame.2, "height": frame.3]]
    }

    private func row(_ index: Int, y: Double, x: Double = 0, width: Double = 402) -> [String: Any] {
        node("Button", "Row \(index)", (x, y, width, 60))
    }

    private func hint(
        _ children: [[String: Any]], hiddenBelow: [CGRect] = [], previous: CGRect? = nil, appPackage: String = "com.example.app"
    ) throws -> String? {
        let data = try JSONSerialization.data(withJSONObject: [node("Application", "App", (0, 0, 402, 874), children: children)])
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: data)
        return IOSSimMoreBelow.hint(
            roots: roots, hiddenBelow: hiddenBelow.map { .init(frame: $0, previous: previous) }, outline: OutlineFormatter.render(tree: roots), appPackage: appPackage)
    }

    @Test("a row that the lower edge cuts")
    func cutByEdge() throws {
        #expect(try hint([row(0, y: 200), row(1, y: 840)]) == "More below: `sim-use scroll down`.")
        // It ends at the edge.
        #expect(try hint([row(0, y: 200), row(1, y: 814)]) == nil)
        #expect(try hint([row(0, y: 200), row(1, y: 814.6)]) == nil)
    }

    @Test("a hidden element below the visible ones")
    func hidden() throws {
        let rows = [row(0, y: 200), row(1, y: 300)]
        #expect(try hint(rows, hiddenBelow: [CGRect(x: 0, y: 880, width: 402, height: 60)]) != nil)
        // On the next page of a pager.
        #expect(try hint(rows, hiddenBelow: [CGRect(x: 402, y: 880, width: 402, height: 60)]) == nil)
        #expect(try hint(rows) == nil)
    }

    @Test("no hint on screens where the sign is not reliable")
    func excluded() throws {
        let cut = row(1, y: 840)
        #expect(try hint([cut], appPackage: "com.apple.springboard") == nil)
        #expect(try hint([cut, node("StaticText", "Page", (0, 100, 402, 20), traits: ["WebContent"])]) == nil)
        #expect(try hint([cut, node("Alert", "Delete?", (50, 300, 300, 200), children: [node("Button", "OK", (60, 400, 280, 44))])]) == nil)
        #expect(try hint([node("WebArea", "Page", (0, 0, 402, 874), children: [cut])]) == nil)
        // A background that is larger than the screen.
        #expect(try hint([node("Image", "Background", (-250, -300, 900, 1500)), node("StaticText", "Title", (0, 400, 402, 20))]) == nil)
        #expect(try hint([cut, node("Keyboard", "", (0, 560, 402, 314))]) == nil)
    }

    @Test("no hint when `scroll down` cannot choose an area, or takes another one")
    func area() throws {
        let lists = [(0.0, "Left"), (201, "Right")].map { node("ScrollArea", $0.1, ($0.0, 100, 201, 774), children: [row(0, y: 840, x: $0.0, width: 201)]) }
        #expect(try hint(lists) == nil)
        #expect(try hint([lists[0], row(1, y: 840, x: 201, width: 201)]) != nil)
        #expect(try hint([node("ScrollArea", "Left", (0, 100, 201, 774), children: [row(0, y: 200, width: 201)]), row(1, y: 840, x: 201, width: 201)]) == nil)
    }

    @Test("the sign must be in the area that `scroll down` moves")
    func otherArea() throws {
        let button = row(9, y: 840)
        let hidden = [CGRect(x: 0, y: 880, width: 402, height: 60)]
        let short = node("ScrollArea", "", (0, 100, 402, 300), children: [row(0, y: 120)])
        #expect(try hint([short, button]) == nil)
        // A sheet, with the page behind it in the same column.
        let sheet = node("Sheet", "", (0, 400, 402, 474), children: [row(0, y: 420, x: 20, width: 362)])
        #expect(try hint([sheet, button]) == nil)
        #expect(try hint([sheet, button], hiddenBelow: hidden) == nil)
        let next = [CGRect(x: 20, y: 880, width: 362, height: 60)]
        #expect(try hint([sheet], hiddenBelow: next, previous: CGRect(x: 20, y: 420, width: 362, height: 60)) != nil)

        let list = node("ScrollArea", "", (0, 100, 402, 774), children: [row(0, y: 120), row(1, y: 760)])
        let last = CGRect(x: 0, y: 760, width: 402, height: 60)
        #expect(try hint([list], hiddenBelow: hidden, previous: last) != nil)
        #expect(try hint([list], hiddenBelow: hidden) == nil, "nothing tells that it is in the list")

        // The next element in reading order can be in the pane beside the list.
        let left = node("ScrollArea", "", (0, 100, 201, 774), children: [row(0, y: 700, width: 201)])
        let before = CGRect(x: 0, y: 700, width: 201, height: 60)
        for (x, isInList) in [(0.0, true), (201, false)] {
            let next = CGRect(x: x, y: 880, width: 201, height: 60)
            #expect((try hint([left], hiddenBelow: [next], previous: before) != nil) == isInList)
        }

        // Below the page, after an element of the page, and in the same column as the list.
        let text = row(2, y: 600)
        #expect(try hint([short, text], hiddenBelow: hidden, previous: CGRect(x: 0, y: 600, width: 402, height: 60)) == nil)
        // The app has the same frame as the list, but the button is not in the list.
        let full = node("ScrollArea", "", (0, 0, 402, 874), children: [row(0, y: 120)])
        #expect(try hint([full, button]) == nil)
    }

    // MARK: - The hidden element

    private func hiddenBelow(_ frames: [CGRect], visible: Set<Int>, open: ClosedRange<CGFloat>) throws -> (frames: [CGRect], previous: [CGRect?], reads: Int) {
        var found: [CutOffElements.HiddenBelow] = [], reads = 0
        _ = try CutOffElements.find(
            all: Array(frames.indices), visible: visible, display: CGRect(x: 0, y: 0, width: 402, height: 874),
            frame: { reads += 1; return frames[$0] },
            hitTest: { point in open.contains(point.y) ? frames.firstIndex { $0.contains(point) } : nil },
            hiddenBelow: { found.append($0) })
        return (found.map(\.frame), found.map(\.previous), reads)
    }

    private func column(from y: CGFloat, count: Int) -> [CGRect] {
        (0..<count).map { CGRect(x: 0, y: y + CGFloat($0) * 60, width: 402, height: 60) }
    }

    @Test("the element after the visible ones is below the screen, or behind a bar at its end")
    func boundary() throws {
        let rows = column(from: 634, count: 8)
        // The first hidden row is outside the screen. Only its frame is read, not that of the row before.
        let outside = try hiddenBelow(rows, visible: [0, 1, 2, 3], open: 0...874)
        #expect(outside.frames == [rows[4]])
        #expect(outside.previous == [nil])
        #expect(outside.reads == 1)
        // A tab bar covers the rows from 754 on.
        let covered = try hiddenBelow(rows, visible: [0, 1], open: 0...754)
        #expect(covered.frames == [rows[2]])
        #expect(covered.previous == [rows[1]])
        #expect(try hiddenBelow(rows, visible: Set(rows.indices), open: 0...874).frames.isEmpty)
    }

    @Test("an element above the screen that comes after a visible one is not below")
    func above() throws {
        // At the end of a page, the title is first and visible, and the first rows are above the screen.
        let title = CGRect(x: 150, y: 73, width: 100, height: 20)
        let rows = [title] + column(from: -120, count: 10)
        #expect(try hiddenBelow(rows, visible: [0, 5, 6, 7, 8, 9, 10], open: 100...874).frames.isEmpty)
        // The row is behind the title bar.
        #expect(try hiddenBelow([title] + column(from: 11, count: 5), visible: [0, 3, 4, 5], open: 100...874).frames.isEmpty)
    }
}
