// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

/// A web page. A hit-test finds the last control at a point.
@MainActor
private final class FakePage {
    static let display = CGRect(x: 0, y: 0, width: 402, height: 874)

    var controls: [(label: String, frame: CGRect)] = []
    private(set) var probes: [CGPoint] = []

    nonisolated static let pid = 2

    static func node(
        _ label: String, _ frame: CGRect, traits: [String] = ["WebContent"], role: String = "AXButton", pid: Int = FakePage.pid
    ) -> [String: Any] {
        [
            "role": role, "pid": pid, "AXLabel": label, "traits": traits,
            "frame": ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height] as [String: Any],
        ]
    }

    static func app(_ children: [[String: Any]]) -> [[String: Any]] {
        var app = node("App", display, traits: [])
        app["children"] = children
        return [app]
    }

    func missing(from children: [[String: Any]] = [], elements: [WebControlRecovery.Element]? = nil) async throws -> [String] {
        try await WebControlRecovery.missing(
            from: Self.app(children),
            elements: elements ?? controls.map { .init(pid: Self.pid, frame: $0.frame, isText: false) },
            display: Self.display
        ) { point in
            self.probes.append(point)
            return self.controls.last { $0.frame.contains(point) }.map { Self.node($0.label, $0.frame) }
        }.compactMap { $0["AXLabel"] as? String }
    }
}

@Suite("Web control recovery")
@MainActor
struct WebControlRecoveryTests {
    private let small = CGRect(x: 100, y: 200, width: 14, height: 14)
    private let other = CGRect(x: 200, y: 200, width: 14, height: 14)

    @Test("adds only the control that the tree does not have, with one hit-test")
    func addsMissing() async throws {
        let page = FakePage()
        page.controls = [("known", small), ("missed", other)]
        // The known control is deep in the tree, and its frame is rounded.
        var group = FakePage.node("group", CGRect(x: 0, y: 100, width: 402, height: 400))
        group["children"] = [FakePage.node("known", small.offsetBy(dx: 0.7, dy: -0.7))]
        #expect(try await page.missing(from: [group]) == ["missed"])
        #expect(page.probes == [CGPoint(x: 207, y: 207)])
    }

    @Test("does not add or test a text")
    func skipsTexts() async throws {
        let page = FakePage()
        page.controls = [("a comma", small)]
        #expect(try await page.missing(elements: [.init(pid: FakePage.pid, frame: small, isText: true)]).isEmpty)
        #expect(page.probes.isEmpty)
    }

    @Test("does not add a control that something covers at its centre")
    func skipsCovered() async throws {
        let page = FakePage()
        page.controls = [("covered", small), ("banner", CGRect(x: 0, y: 205, width: 402, height: 300))]
        #expect(try await page.missing(elements: [.init(pid: FakePage.pid, frame: small, isText: false)]).isEmpty)
    }

    @Test("does not test a control with its centre off the screen, or without a size")
    func skipsOffScreen() async throws {
        let page = FakePage()
        page.controls = [("below", CGRect(x: 100, y: 860, width: 50, height: 40)), ("empty", CGRect(x: 100, y: 100, width: 0, height: 0))]
        #expect(try await page.missing().isEmpty)
        #expect(page.probes.isEmpty)
    }

    @Test("adds a control one time when the list has it two times")
    func addsOnce() async throws {
        let page = FakePage()
        page.controls = [("twice", small), ("twice", small)]
        #expect(try await page.missing() == ["twice"])
        #expect(page.probes.count == 1)
    }

    @Test("a hit-test that fails does not stop the others")
    func failedHitTest() async throws {
        struct Failure: Error {}
        let added = try await WebControlRecovery.missing(
            from: FakePage.app([]), elements: [.init(pid: FakePage.pid, frame: small, isText: false), .init(pid: FakePage.pid, frame: other, isText: false)],
            display: FakePage.display
        ) { point in
            if self.small.contains(point) { throw Failure() }
            return FakePage.node("other", self.other)
        }
        #expect(added.count == 1)
        #expect(added.first?["synthesized"] as? Bool == true)
    }

    @Test("does not add another element that is at the same place now")
    func changedPage() async throws {
        for answer in [FakePage.node("other page", small, pid: 3), FakePage.node("text", small, role: "AXStaticText")] {
            let added = try await WebControlRecovery.missing(
                from: FakePage.app([]), elements: [.init(pid: FakePage.pid, frame: small, isText: false)], display: FakePage.display
            ) { _ in answer }
            #expect(added.isEmpty)
        }
    }

    @Test("a cancelled hit-test ends the read")
    func cancelledHitTest() async {
        await #expect(throws: CancellationError.self) {
            try await WebControlRecovery.missing(
                from: FakePage.app([]), elements: [.init(pid: FakePage.pid, frame: small, isText: false)], display: FakePage.display
            ) { _ in throw CancellationError() }
        }
    }

    @Test("a cancelled task ends the read before a request and without a candidate")
    func cancelledTask() async {
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            var reads = 0
            #expect(throws: CancellationError.self) {
                try WebControlRecovery.listing(of: [1, 2]) { _ in reads += 1; return nil }
            }
            #expect(reads == 0)
            await #expect(throws: CancellationError.self) {
                try await WebControlRecovery.missing(from: FakePage.app([]), elements: [], display: FakePage.display) { _ in nil }
            }
        }
        await task.value
    }

    @Test("reads at most the limit, and says so only when there are more", arguments: [0, 1])
    func limit(extra: Int) async throws {
        var reads = 0
        let items = Array(0..<(WebControlRecovery.limit + extra))
        let result = try await complete(FakePage.app([FakePage.node("known", small)])) {
            try WebControlRecovery.listing(of: items) { _ in reads += 1; return nil }
        }
        #expect(reads == WebControlRecovery.limit)
        #expect(result.advisory == (extra == 0 ? nil : WebControlRecovery.limitAdvisory))
    }

    @Test("a list that cannot be read keeps the tree")
    func failedList() async throws {
        struct Failure: Error {}
        let result = try await AccessibilityRead.run {
            try await complete(FakePage.app([FakePage.node("known", small)])) {
                try await AccessibilityRead.requests(udid: "U") { throw Failure() }
            }
        }
        #expect((result.roots[0]["children"] as? [[String: Any]])?.count == 1)
        #expect(result.advisory == nil)
    }

    @Test("a list without an answer fails the read")
    func listWithoutAnswer() async {
        await #expect(throws: AccessibilityNoAnswerError(udid: "U", detail: "No answer.")) {
            try await AccessibilityRead.run {
                try await complete(FakePage.app([FakePage.node("known", small)])) {
                    try await AccessibilityRead.requests(udid: "U") { throw CLIError(errorDescription: "No answer.") }
                }
            }
        }
    }

    @Test("a dialog of the page, which hides the page, does not read the list")
    func pageDialog() async throws {
        // Safari shows the dialog with its own elements.
        var alert = FakePage.node("example.com", CGRect(x: 60, y: 350, width: 280, height: 160), traits: [], role: "AXGroup", pid: 1)
        alert["children"] = [
            FakePage.node("Are you sure?", small, traits: ["StaticText"], role: "AXStaticText", pid: 1),
            FakePage.node("Close", other, traits: ["Button"], pid: 1),
        ]
        var lists = 0
        let result = try await complete(FakePage.app([alert])) { lists += 1; return .init() }
        #expect(lists == 0)
        #expect(result.added == 0)
    }

    private func complete(
        _ roots: [[String: Any]], list: () async throws -> WebControlRecovery.Listing
    ) async throws -> WebControlRecovery.Result {
        try await WebControlRecovery.complete(roots, display: FakePage.display, logger: SimUseLogger(), list: list) { _ in nil }
    }

    @Test("adds the controls after the children of the app")
    func appends() {
        let roots = FakePage.app([FakePage.node("first", small)])
        let children = WebControlRecovery.append([FakePage.node("added", other)], to: roots)[0]["children"] as? [[String: Any]]
        #expect(children?.compactMap { $0["AXLabel"] as? String } == ["first", "added"])
    }

    @Test("a tree has web content only when an element has the trait")
    func webContent() {
        #expect(!WebControlRecovery.hasWebContent(FakePage.app([FakePage.node("native", small, traits: ["Button"])])))
        var group = FakePage.node("group", small, traits: [])
        group["children"] = [FakePage.node("link", small)]
        #expect(WebControlRecovery.hasWebContent(FakePage.app([group])))
    }
}
