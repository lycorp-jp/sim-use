// SPDX-License-Identifier: Apache-2.0
import Foundation
@testable import iOSSimBackend
import Testing

@MainActor
@Suite("Deep read — elements that only the deeper tree has")
struct DeepReadMergeTests {
    private let display = CGRect(x: 0, y: 0, width: 400, height: 800)

    private func node(_ role: String, _ label: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double,
                      pid: Int = 1, children: [[String: Any]] = []) -> [String: Any] {
        ["role": role, "AXLabel": label, "pid": pid, "AXFrame": "{{\(x), \(y)}, {\(width), \(height)}}",
         "frame": ["x": x, "y": y, "width": width, "height": height], "children": children]
    }

    private func app(_ children: [[String: Any]], pid: Int = 1) -> [[String: Any]] {
        [node("AXApplication", "App", 0, 0, 400, 800, pid: pid, children: children)]
    }

    private func labels(_ tree: [[String: Any]]) -> [String] {
        DeepRead.flatten(tree).dropFirst().map(\.label)
    }

    /// The hit-test answers with the topmost element of `screen`, the last one that has the point.
    private func merge(_ base: [[String: Any]], _ extra: [[String: Any]], screen: [[String: Any]],
                       nested: [String: Any]? = nil) async -> (tree: [[String: Any]], outcome: DeepRead.Outcome) {
        let outcome = await DeepRead.confirm(
            base: base, extra: extra, display: display, maxProbes: 100,
            probe: { point in screen.last { CollapsedChildrenRecovery.rect(of: $0)?.contains(point) == true } },
            nestedProbe: { _ in nested })
        return (DeepRead.append(outcome.added, to: base), outcome)
    }

    @Test("adds an element that is on top")
    func addsVisible() async {
        let save = node("AXButton", "Save", 20, 100, 40, 40), send = node("AXButton", "Send", 80, 100, 40, 40)
        let (tree, outcome) = await merge(app([save]), app([save, send]), screen: [save, send])
        #expect(labels(tree) == ["Save", "Send"])
        #expect(outcome.probes == 1)
    }

    @Test("does not add an element below another one, and does not probe its text")
    func refusesCovered() async {
        let ok = node("AXButton", "OK", 100, 300, 200, 200)
        let below = node("AXButton", "Below", 150, 350, 100, 40, children: [node("AXStaticText", "Below", 170, 360, 60, 20)])
        let (tree, outcome) = await merge(app([ok]), app([below, ok]), screen: [below, ok])
        #expect(labels(tree) == ["OK"])
        #expect(outcome.probes == 1)
    }

    @Test("does not add a text again that the first tree has in the value")
    func textInValue() async {
        var text = node("AXStaticText", "", 20, 100, 340, 26); text["AXValue"] = "By signing up you agree"
        let same = node("AXStaticText", "By signing up you agree", 20, 100, 340, 26)
        var area = node("AXTextArea", "", 20, 100, 340, 36); area["AXValue"] = "By signing up you agree"
        let (tree, outcome) = await merge(app([text]), app([area, same]), screen: [text])
        #expect(outcome.added.isEmpty)
        #expect(DeepRead.flatten(tree).count == 2)
        // The text view itself is another element, also when it has the same text.
        let nodes = DeepRead.flatten([text, area])
        #expect(!DeepRead.isSame(nodes[0], nodes[1]))
    }

    @Test("sees that a sheet came after the first tree, also when the old screen is still in the second one")
    func sheetBetweenTrees() async {
        let old = node("AXButton", "Shared", 20, 100, 100, 40)
        let sheet = [node("AXButton", "Shared", 20, 500, 100, 40), node("AXButton", "Done", 300, 450, 60, 40)]
        let (_, outcome) = await merge(app([old]), app([old] + sheet), screen: [old] + sheet)
        #expect(!outcome.added.isEmpty)
        func hasChanged(_ new: [[String: Any]]) -> Bool {
            DeepRead.hasScreenChanged(adding: outcome.added, from: app([old]), to: app(new), display: display)
        }
        #expect(hasChanged([old] + sheet))
        // The new screen can have only elements that the default tree does not name.
        #expect(hasChanged([node("AXTabGroup", "", 20, 500, 200, 40)]))
        #expect(hasChanged([node("AXButton", "Shared", 20, 300, 100, 40)]))
        #expect(!hasChanged([old]))
    }

    @Test("sees that a sheet came after the hit-tests, with the old screen still in the tree")
    func sheetAfterHitTests() async {
        let old = [node("AXButton", "Shared", 20, 100, 100, 40), node("AXTabGroup", "", 20, 300, 200, 40)]
        let week = node("AXRadioButton", "Week", 20, 300, 100, 40)
        let added = await merge(app(old), app(old + [week]), screen: old + [week]).outcome.added
        #expect(added.map(\.label) == ["Week"])
        func hasChanged(with new: [[String: Any]]) -> Bool {
            DeepRead.hasScreenChanged(adding: added, from: app(old), to: app(old + new), display: display)
        }
        #expect(hasChanged(with: [node("AXSheet", "", 0, 250, 400, 550), node("AXButton", "Delete", 20, 300, 100, 40)]))
        #expect(hasChanged(with: [node("AXButton", "Delete", 20, 290, 100, 50)]))
        #expect(hasChanged(with: [node("AXSheet", "", 0, 500, 400, 300)]))
        // A new element at another place, such as a message, covers nothing.
        #expect(!hasChanged(with: [node("AXStaticText", "Saved", 20, 700, 100, 20)]))
        #expect(!hasChanged(with: []))
    }

    @Test("adds a link when the hit is the text that has it")
    func addsLinkInText() async {
        let text = node("AXStaticText", "Read the Terms", 20, 100, 200, 20)
        let link = node("AXLink", "Terms", 100, 100, 50, 20)
        var parent = text; parent["children"] = [link]
        let (tree, outcome) = await merge(app([text]), app([parent]), screen: [text])
        #expect(labels(tree) == ["Read the Terms", "Terms"])
    }

    @Test("adds an element below a full-screen container only when the container lets touches through", arguments: [true, false])
    func openContainer(isOpen: Bool) async {
        let card = node("AXButton", "Search", 0, 600, 400, 50), marker = node("AXGenericElement", "Station", 100, 200, 30, 30)
        let container = node("AXGroup", "", 0, 0, 400, 800)
        let dimming = node("AXGroup", "", 0, 0, 400, 800)
        let nested = node("AXGroup", "", 0, 0, 400, 800, children: isOpen ? [dimming, card] : [card])
        let (tree, outcome) = await merge(app([card]), app([marker, card]), screen: [marker, container], nested: nested)
        #expect(labels(tree) == (isOpen ? ["Search", "Station"] : ["Search"]))
    }

    @Test("does not merge when the screen scrolled between the reads")
    func moved() async {
        let old = node("AXButton", "Row", 20, 100, 200, 40), new = node("AXButton", "Row", 20, 400, 200, 40)
        let link = node("AXLink", "Terms", 20, 500, 60, 20)
        let (tree, outcome) = await merge(app([old]), app([new, link]), screen: [new, link])
        #expect(labels(tree) == ["Row"])
        #expect(outcome.screenChanged)
    }

    @Test("does not merge the trees of two screens", arguments: [1, 2])
    func otherScreen(pid: Int) async {
        let old = ["A", "B", "C"].enumerated().map { node("AXButton", $1, 20, 100 + 60 * Double($0), 100, 40) }
        let new = ["D", "E", "F"].enumerated().map { node("AXButton", $1, 200, 100 + 60 * Double($0), 100, 40) }
        let (tree, outcome) = await merge(app(old), app(new, pid: pid), screen: new)
        #expect(labels(tree) == ["A", "B", "C"])
        #expect(outcome.screenChanged)
        #expect(outcome.probes == 0)
    }

    /// Settings › General › Keyboard on iOS 26.5, after one scroll. The deeper tree has a row for each
    /// of the 14 switches, but no switch.
    @Test("a switch and its row are one element when the trees are compared",
          arguments: ["same", "scrolled", "scrolled a little", "other identifiers", "row beside the switch", "row smaller than the switch"])
    func rowInsteadOfSwitch(_ reason: String) async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/deep-read-switches.json")
        let trees = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [[Any]]])
        func tree(_ name: String, change: Bool = false) throws -> [[String: Any]] {
            app(try #require(trees[name]).map { item in
                let role = item[0] as? String ?? "", id = item[2] as? String ?? ""
                var frame = item[3...].compactMap { ($0 as? NSNumber)?.doubleValue }
                // Only the rows change, so that no other element shows the scroll.
                let isRow = change && role == "AXGroup"
                if isRow { frame[1] += ["scrolled": 200, "scrolled a little": 10][reason] ?? 0 }
                if isRow, reason == "row beside the switch" { frame[0] += 340 }
                if isRow, reason == "row smaller than the switch" { frame = [frame[0] + 100, frame[1] + 20, frame[2] - 200, frame[3] - 40] }
                var raw = node(role, item[1] as? String ?? "", frame[0], frame[1], frame[2], frame[3])
                raw["AXUniqueId"] = isRow && reason == "other identifiers" ? "other-" + id : id
                return raw
            })
        }
        let base = try tree("normal")
        let (merged, outcome) = await merge(base, try tree("deep", change: true), screen: [])
        #expect(outcome.screenChanged == (reason != "same"))
        #expect(labels(merged) == labels(base))
    }

    /// Only the deeper tree can have a row instead of the switch. In a second normal tree, it is another screen.
    @Test("a row is not a switch when two normal trees are compared")
    func rowInSecondNormalTree() async {
        func item(_ role: String, _ label: String, _ id: String, _ y: Double) -> [String: Any] {
            var raw = role == "AXGroup" ? node(role, label, 20, y - 12, 360, 52) : node(role, label, 36, y, 328, 28)
            raw["AXUniqueId"] = id
            return raw
        }
        let old = [item("AXHeading", "Alerts", "", 60), item("AXCheckBox", "Sound", "sound", 120), item("AXCheckBox", "Banner", "banner", 180)]
        let link = node("AXLink", "Learn more", 20, 500, 100, 20)
        let added = await merge(app(old), app(old + [link]), screen: old + [link]).outcome.added
        #expect(added.map(\.label) == ["Learn more"])
        let new = [item("AXHeading", "Summary", "", 60), item("AXGroup", "", "sound", 120), item("AXGroup", "", "banner", 180)]
        #expect(DeepRead.hasScreenChanged(adding: added, from: app(old), to: app(new), display: display))
    }

    @Test("a confirmed element that the probes also found is in the tree one time")
    func confirmedBeforeTheProbes() async {
        let title = node("AXStaticText", "Title", 20, 20, 100, 20), save = node("AXButton", "Save", 20, 100, 40, 40)
        let confirmed = await merge(app([title]), app([title, save]), screen: [title, save]).outcome.added
        #expect(confirmed.map(\.label) == ["Save"])
        #expect(labels(DeepRead.append(confirmed, to: app([title, save]))) == ["Title", "Save"])
    }

    // The header of a date picker. The normal tree has only "Month". On a button in it, the
    // hit-test of a test client returns the button, and the one of another client returns "Month".
    private var month: [String: Any] { node("AXButton", "Month", 30, 148, 340, 38) }
    private var next: [String: Any] { node("AXButton", "Next Month", 334, 148, 36, 38) }
    private func with(_ children: [[String: Any]], in parent: [String: Any]) -> [String: Any] {
        var parent = parent
        parent["children"] = children
        return parent
    }

    private func parent(of label: String, in tree: [[String: Any]]) -> String? {
        let nodes = DeepRead.flatten(tree)
        return nodes.first { $0.label == label }?.parent.map { nodes[$0].label }
    }

    @Test("a part of a control goes below the control, and the other elements below the root")
    func placeInTree() async {
        let save = node("AXButton", "Save", 20, 500, 40, 40)
        let (tree, _) = await merge(app([month]), app([with([next], in: month), save]), screen: [month, next, save])
        #expect(labels(tree) == ["Month", "Next Month", "Save"])
        #expect(parent(of: "Next Month", in: tree) == "Month")
        #expect(parent(of: "Save", in: tree) == "App")
    }

    @Test("an element without its owner in the tree goes below the root, not below another parent")
    func ownerIsNotInTree() async {
        let confirmed = await merge(app([month]), app([with([next], in: month)]), screen: [month, next]).outcome.added
        let card = node("AXCell", "Card", 0, 100, 400, 300, children: [node("AXStaticText", "July 2026", 30, 148, 100, 38)])
        #expect(parent(of: "Next Month", in: DeepRead.append(confirmed, to: app([card]))) == "App")
        // Also when a control farther up is in the tree. A control without a name is not added.
        let unnamed = node("AXButton", "", 30, 148, 340, 38, children: [next])
        let nested = await merge(app([card]), app([with([unnamed], in: card)]), screen: [card, next]).outcome.added
        #expect(nested.map(\.label) == ["Next Month"])
        #expect(parent(of: "Next Month", in: DeepRead.append(nested, to: app([card]))) == "App")
        // The owner can be deeper in the tree.
        let tree = DeepRead.append(confirmed, to: app([with([month], in: card)]))
        #expect(parent(of: "Next Month", in: tree) == "Month")
    }

    // The control in front has the name of the owner, and the hit-test returns it.
    @Test("of two overlapping controls with one name, only the identifier shows the owner", arguments: [true, false])
    func twoOwners(haveIdentifiers: Bool) async {
        func month(_ x: Double, _ id: String) -> [String: Any] {
            var raw = node("AXButton", "Month", x, 100, 300, 40)
            if haveIdentifiers { raw["AXUniqueId"] = id }
            return raw
        }
        let back = month(10, "back"), front = month(60, "front"), next = node("AXButton", "Next", 200, 100, 40, 40)
        for controls in [[back, front], [front, back]] {
            let (tree, _) = await merge(app(controls), app([with([next], in: back), front]), screen: [back, next, front])
            let nodes = DeepRead.flatten(tree)
            let parent = nodes.first { $0.label == "Next" }?.parent.map { nodes[$0] }
            #expect(parent?.label == (haveIdentifiers ? "Month" : "App"))
            #expect(parent?.identifier == (haveIdentifiers ? "back" : ""))
        }
    }

    @Test("a part goes below its owner when both are new")
    func ownerIsNew() async {
        let title = node("AXStaticText", "Title", 20, 20, 100, 20)
        let (tree, _) = await merge(app([title]), app([title, with([next], in: month)]), screen: [title, month, next])
        #expect(labels(tree) == ["Title", "Month", "Next Month"])
        #expect(parent(of: "Next Month", in: tree) == "Month")
        #expect(parent(of: "Month", in: tree) == "App")
    }

    @Test("a part of a control is covered only when another control gets its touch")
    func partBehindABar() async throws {
        let confirmed = await merge(app([month]), app([with([next], in: month)]), screen: [month, next]).outcome.added
        func covered(_ tree: [[String: Any]], by front: [String: Any]) throws -> [String?] {
            // `CoveredElements` reads the type and not the role.
            func typed(_ raw: [String: Any]) -> [String: Any] {
                var raw = raw
                raw["type"] = (raw["role"] as? String).map { String($0.dropFirst(2)) }
                raw["children"] = (raw["children"] as? [[String: Any]] ?? []).map(typed)
                return raw
            }
            let hit = try #require(DeepRead.flatten([front]).first)
            let found = CoveredElements.suspects(in: tree.map(typed), display: display)
            return try CoveredElements.confirm(found) { _ in
                .init(frame: hit.frame ?? .zero, label: hit.label, identifier: nil)
            }.map(\.label)
        }
        #expect(try covered(DeepRead.append(confirmed, to: app([month])), by: month).isEmpty)
        // A bar that came after the hit-tests of the deep read.
        let tab = node("AXRadioButton", "Hoard", 300, 140, 100, 54)
        #expect(try covered(DeepRead.append(confirmed, to: app([month, tab])), by: tab) == ["Next Month"])
    }
}
