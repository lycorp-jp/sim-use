// SPDX-License-Identifier: Apache-2.0
@testable import AndroidBackend
import Foundation
import SimUseCore
import Testing

/// Positions and actions are from an API 36 emulator (docs/ai/055).
struct AndroidMoreBelowTests {
    private static let plain = "More below: `sim-use scroll down`."

    private func node(
        _ name: String = "android.view.View", _ edges: [Int] = [0, 0, 1080, 2400], text: String = "",
        actions: [String]? = nil, scrollable: Bool? = nil, visible: Bool = true, children: [ElementNode] = []
    ) -> ElementNode {
        ElementNode(
            resourceId: "", package: "app", className: name, text: text, contentDescription: "",
            boundsInScreen: .init(left: edges[0], top: edges[1], right: edges[2], bottom: edges[3]),
            scrollable: scrollable ?? (actions != nil), visibleToUser: visible,
            scrollActions: actions ?? [], children: children
        )
    }

    private func rows(_ count: Int = 3) -> [ElementNode] {
        (0..<count).map { node("android.widget.TextView", [0, 400 + $0 * 100, 1080, 500 + $0 * 100], text: "Row \($0)") }
    }

    private func read(_ children: ElementNode...) -> Outline {
        AndroidOutlineRenderer.render(root: node("android.widget.FrameLayout", children: children))
    }

    private func hint(_ children: ElementNode...) -> String? {
        let outline = AndroidOutlineRenderer.render(root: node("android.widget.FrameLayout", children: children))
        let last = outline.text.split(separator: "\n").last.map(String.init)
        let found = last?.hasPrefix("More below") == true ? last : nil
        #expect(outline.moreBelow == (found != nil))
        return found
    }

    @Test func isTheLastLine() {
        let list = node("androidx.recyclerview.widget.RecyclerView", [0, 384, 1080, 2337], actions: ["forward", "down"], children: rows())
        #expect(read(list).text.hasSuffix("\n\n\(Self.plain)\n"))
    }

    @Test(arguments: [
        (["forward", "down"], true), (["up", "down", "forward", "backward"], true),
        (["up", "backward"], false), ([], false),
        // No direction: the rows tell that the list runs down.
        (["forward"], true), (["forward", "backward"], true), (["backward"], false),
        (["right", "forward"], false), (["left", "right", "forward", "backward"], false),
    ])
    func actions(_ actions: [String], expected: Bool) {
        let list = node("androidx.recyclerview.widget.RecyclerView", [0, 384, 1080, 2337], actions: actions, scrollable: true, children: rows())
        #expect(hint(list) == (expected ? Self.plain : nil))
    }

    @Test func aPagerOrAGridDoesNotTellADirection() {
        let page = node(text: "Page")
        #expect(hint(node("androidx.viewpager.widget.ViewPager", actions: ["forward"], children: [page])) == nil)
        let cards = (0..<3).map { node("android.view.View", [20 + $0 * 400, 400, 400 + $0 * 400, 700], text: "Card \($0)") }
        #expect(hint(node("androidx.recyclerview.widget.RecyclerView", [0, 384, 1080, 720], actions: ["forward"], children: cards)) == nil)
        let grid: [ElementNode] = cards + (0..<3).map { (i: Int) -> ElementNode in node("android.view.View", [20 + i * 400, 720, 400 + i * 400, 1000], text: "Card \(i)") }
        #expect(hint(node("androidx.recyclerview.widget.RecyclerView", [0, 384, 1080, 1020], actions: ["forward"], children: grid)) == nil)
    }

    @Test func aScrollViewRunsDown() {
        #expect(hint(node("android.widget.ScrollView", [0, 0, 1080, 2126], actions: ["forward"], children: [node(text: "Contacts")])) == Self.plain)
        #expect(hint(node("android.widget.HorizontalScrollView", [0, 0, 1080, 900], actions: ["forward"], children: rows())) == nil)
    }

    /// The list on the Settings home page fills its parent and always says `backward`.
    @Test func theParentOfAListAnswersForIt() {
        func settings(_ actions: [String]) -> ElementNode {
            node("android.widget.ScrollView", [0, 384, 1080, 2337], actions: actions, children: [
                node("androidx.recyclerview.widget.RecyclerView", [0, 384, 1080, 2337], actions: ["backward"], children: rows()),
            ])
        }
        #expect(hint(settings(["forward", "down"])) == Self.plain)
        #expect(hint(settings(["up", "backward"])) == nil)
    }

    @Test func namesTheAreaWhenScrollCannotChoose() {
        let tabs = node("android.widget.HorizontalScrollView", [0, 200, 1080, 300], actions: ["right", "forward"], children: [node(text: "Tab")])
        let list = node("android.widget.ListView", [0, 300, 1080, 2500], actions: ["down", "forward"], children: rows())
        #expect(hint(tabs, list) == "More below: `sim-use scroll down --in 0,300,1080,2100`.")
    }

    @Test func ignoresHiddenListsAndFieldsThatScrollTheirText() {
        #expect(hint(node("android.widget.ListView", actions: ["down"], visible: false, children: rows())) == nil)
        #expect(hint(node("android.widget.ListView", [0, 2400, 1080, 3000], actions: ["down"], children: rows())) == nil)
        #expect(hint(node("android.widget.EditText", [0, 300, 1080, 600], text: "Long", actions: ["down", "forward"])) == nil)
        #expect(hint(node("android.widget.NumberPicker", [0, 300, 200, 600], actions: ["forward", "backward"], children: rows())) == nil)
    }

    /// Chrome says `down` at the end of a page too, so its actions do not count.
    @Test func aPageContinuesOnlyWithTextBelowTheEdge() {
        func page(_ children: ElementNode..., scrollable: Bool = true) -> ElementNode {
            node("android.webkit.WebView", [0, 279, 1082, 2337], actions: ["down", "forward"], scrollable: scrollable, children: children)
        }
        let seen = node("android.widget.TextView", [21, 2245, 168, 2297], text: "Row 59")
        let below = node("android.widget.TextView", [21, 2337, 168, 2337], text: "Row 60", visible: false)
        let above = node("android.widget.TextView", [21, 279, 168, 279], text: "Row 0", visible: false)
        let empty = node("android.view.View", [21, 2337, 1063, 2337], visible: false)
        #expect(hint(page(seen, node("android.view.View", [21, 2337, 1063, 2337], visible: false, children: [below]))) == Self.plain)
        #expect(hint(page(above, seen, empty)) == nil)
        #expect(hint(page(seen, below, scrollable: false)) == nil)
        // An app wraps the page in a second WebView that does not scroll.
        #expect(hint(node("android.webkit.WebView", [0, 132, 1080, 2337], children: [page(seen, below)])) == Self.plain)
        #expect(hint(node("android.webkit.WebView", [0, 132, 1080, 2337], children: [page(seen)])) == nil)
        let inner = node("android.view.View", [21, 454, 1063, 900], actions: ["down", "forward"], children: [seen])
        #expect(hint(page(inner)) == nil)
    }

    /// The page or list can be the whole window, without a parent.
    @Test func theRootOfTheWindowCounts() {
        func last(_ root: ElementNode) -> Bool { AndroidOutlineRenderer.render(root: root).moreBelow }
        let inner = node("android.view.View", [0, 0, 1080, 1000], actions: ["down", "forward"], children: rows())
        let below = node("android.widget.TextView", [21, 2400, 168, 2400], text: "Row 60", visible: false)
        #expect(!last(node("android.webkit.WebView", actions: ["down", "forward"], children: [inner])))
        #expect(last(node("android.webkit.WebView", actions: ["down", "forward"], children: [inner, below])))
        #expect(last(node("android.widget.ListView", actions: ["down", "forward"], children: rows())))
    }

    /// `scroll` refuses an area with a side of less than 24.
    @Test func anAreaThatScrollRefusesGivesNoHint() {
        func list(_ top: Int) -> ElementNode { node("android.widget.ListView", [0, top, 1080, 3088], actions: ["down"], children: rows()) }
        #expect(hint(list(2388)) == nil)
        #expect(hint(list(2376)) == Self.plain)
    }

    /// The bridge puts the windows of a popup beside the page behind it.
    @Test func thePopupComesBeforeThePage() {
        func screen(_ popup: [String]) -> String {
            let behind = node("android.widget.ListView", actions: ["down"], children: rows())
            let menu = node("android.widget.ListView", [200, 300, 800, 900], actions: popup, scrollable: true, children: rows())
            let root = node(AndroidOutlineRenderer.multiWindowMarker, children: [behind, node("android.widget.FrameLayout", [200, 300, 800, 900], children: [menu])])
            return AndroidOutlineRenderer.render(root: root).text
        }
        #expect(screen(["backward"]).contains("More below: `sim-use scroll down --in 0,0,"))
        #expect(screen(["down"]).contains("--in 200,300,600,600"))
    }

    @Test func anOlderBridgeDoesNotSendTheActions() throws {
        func decode(_ extra: String) throws -> ElementNode {
            try JSONDecoder().decode(ElementNode.self, from: Data("""
            {"resourceId":"","package":"app","className":"android.widget.ListView","text":"","contentDescription":"",
             "boundsInScreen":{"left":0,"top":0,"right":1080,"bottom":2400},"scrollable":true\(extra)}
            """.utf8))
        }
        #expect(try decode("").scrollActions == [])
        #expect(hint(try decode("")) == nil)
        #expect(hint(try decode(#","scrollActions":["forward","down","later"]"#)) == Self.plain)
    }

    /// Every client decodes the tree this way, so one from before `scrollActions` skips that key.
    @Test func anUnknownKeyInTheTreeIsIgnored() throws {
        let tree = Data(#"{"resourceId":"","package":"app","className":"a","text":"","contentDescription":"","boundsInScreen":{"left":0,"top":0,"right":1,"bottom":1},"scrollable":true,"addedLater":["down"]}"#.utf8)
        #expect(try JSONDecoder().decode(ElementNode.self, from: tree).scrollable)
    }

    @Test func jsonHasTheKeyOnlyWhenTrue() throws {
        func json(_ more: Bool?) throws -> String {
            let screen = Outline.Frame(x: 0, y: 0, width: 1, height: 1)
            return String(decoding: try JSONEncoder().encode(DescribeUIResult(
                platform: .android, raw: nil, outline: "", entries: [], lists: [], screen: screen,
                appLabel: "", appPackage: "", moreBelow: more
            )), as: UTF8.self)
        }
        #expect(try json(true).contains(#""moreBelow":true"#))
        #expect(try !json(nil).contains("moreBelow"))
    }
}
