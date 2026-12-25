// SPDX-License-Identifier: Apache-2.0
import XCTest
@testable import AndroidBackend
import SimUseCore

final class AndroidWebViewTests: XCTestCase {
    private func root(_ children: [ElementNode], package: String = "app") -> ElementNode {
        ElementNode(
            resourceId: "", package: package, className: "android.widget.FrameLayout",
            text: "", contentDescription: "",
            boundsInScreen: .init(left: 0, top: 0, right: 1080, bottom: 2400), children: children
        )
    }

    private func web(_ children: [ElementNode] = []) -> ElementNode {
        ElementNode(
            resourceId: "", package: "app", className: "android.webkit.WebView",
            text: "", contentDescription: "",
            boundsInScreen: .init(left: 0, top: 132, right: 1080, bottom: 2337), clickable: true, children: children
        )
    }

    private func field(_ text: String = "", top: Int = 600, visible: Bool = true) -> ElementNode {
        ElementNode(
            resourceId: "", package: "app", className: "android.widget.EditText",
            text: text, contentDescription: "", hintText: "Search",
            boundsInScreen: .init(left: 10, top: top, right: 310, bottom: top + 80),
            clickable: true, visibleToUser: visible
        )
    }

    func testOnlyUnnamedWebFieldsShowTapAdviceInPrintOrder() throws {
        let tree = root([web([field(), field("Filled", top: 800)]), field(top: 20)])
        let outline = AndroidOutlineRenderer.render(root: tree)
        let fields = outline.entries.filter { $0.role == "TextField" }
        XCTAssertEqual(fields.map(\.label), ["", "", "Filled"])
        XCTAssertEqual(fields.map(\.hint), ["Search", "Search", "Search"])
        let lines = outline.text.split(separator: "\n").filter { $0.contains("hint=") }
        XCTAssertEqual(lines.count, 1)
        let line = try XCTUnwrap(lines.first)
        XCTAssertTrue(line.contains("hint=\"Search\""))
        let target = try XCTUnwrap(fields.first { $0.frame.y == 600 })
        XCTAssertTrue(line.trimmingCharacters(in: .whitespaces).hasPrefix("@\(target.aliases.at) "))
        XCTAssertTrue(line.contains("tap by @N or coordinates"))
        XCTAssertThrowsError(try AndroidSelectorResolver.resolve(
            selector: AndroidSelector(label: "Search"), entries: outline.entries
        ))
    }

    private func read(_ trees: [ElementNode], polls: Int) throws -> AndroidDeviceController.Observation {
        var index = 0
        var delays: [TimeInterval] = []
        let observation = try AndroidDescribeUICommand.readForUI(
            observe: {
                let tree = trees[min(index, trees.count - 1)]
                index += 1
                return .init(root: tree, raw: Data([UInt8(index)]), display: nil, options: .default)
            },
            poll: { delays.append($0) }
        )
        XCTAssertEqual(index, polls + 1)
        XCTAssertEqual(delays, Array(repeating: 0.2, count: polls))
        XCTAssertEqual(observation.raw, Data([UInt8(polls + 1)]))
        return observation
    }

    func testStopsOnTheFirstChildAndKeepsTheLastTree() throws {
        let empty = root([web()])
        let ready = root([web([field()])])
        for count in 0...3 {
            let result = try read(Array(repeating: empty, count: count) + [ready], polls: count)
            XCTAssertEqual(result.root, ready)
            XCTAssertEqual(result.outline.entries.last?.hint, "Search")
        }
        let blank = try read([empty], polls: 3)
        XCTAssertEqual(blank.outline.entries.map(\.role), ["WebView"])
    }

    func testSkipsOtherScreensAndStopsEvenWhenTheChildIsFiltered() throws {
        let empty = root([web()])
        let hidden = root([web([field(visible: false)])])
        XCTAssertEqual(try read([empty, hidden], polls: 1).root, hidden)
        XCTAssertEqual(try read([root([field()])], polls: 0).outline.entries.count, 1)
        _ = try read([root([web(), field(top: 20)])], polls: 0)
        let changed = root([web()], package: "other")
        XCTAssertEqual(try read([empty, changed], polls: 1).root, changed)
    }

    func testUncachedResultUsesOneFrameForRawDataAndEntries() throws {
        let ready = root([web([field()])])
        let serial = "test-web-\(UUID().uuidString)"
        let bytes = try JSONEncoder().encode(ready)
        var trees = [root([web()]), ready]
        let frame = try AndroidDescribeUICommand.readForUI(
            observe: {
                let tree = trees.removeFirst()
                return .init(root: tree, raw: try JSONEncoder().encode(tree), display: nil, options: .default)
            },
            poll: { _ in }
        )
        let controller = AndroidDeviceController()
        let result = try controller.result(for: frame, serial: serial, includeRaw: true, writeCache: false)
        XCTAssertEqual(result.raw, try JSONValue.decode(from: bytes))
        XCTAssertEqual(result.entries.last?.hint, "Search")
        XCTAssertNil(result.snapshotId)
    }

    func testFailedReadDoesNotReturnThePreviousFrame() {
        enum Failure: Error { case disconnected }
        var calls = 0
        XCTAssertThrowsError(try AndroidDescribeUICommand.readForUI(
            observe: {
                calls += 1
                if calls > 1 { throw Failure.disconnected }
                return .init(root: self.root([self.web()]), raw: Data(), display: nil, options: .default)
            },
            poll: { _ in }
        ))
        XCTAssertEqual(calls, 2)
    }
}
