// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import SimUseCore

private func item(
    _ label: String,
    role: String = "Button",
    alias: Int? = nil,
    x: Int = 0,
    y: Int = 0,
    value: String? = nil,
    states: [String] = [],
    id: String? = nil
) -> OutlineDiff.Item {
    OutlineDiff.Item(
        alias: alias, role: role, label: label, value: value,
        frame: Outline.Frame(x: x, y: y, width: 100, height: 40),
        states: states, uniqueId: id, resourceId: nil
    )
}

@Suite("OutlineDiff")
struct OutlineDiffTests {
    @Test("the same screen with other numbers has no changes")
    func renumbered() {
        let old = [item("Save", alias: 1), item("Cancel", alias: 2, y: 50)]
        let new = [item("Save", alias: 4), item("Cancel", alias: 5, y: 50)]
        let diff = OutlineDiff.between(old: old, new: new)
        #expect(diff.isEmpty)
        #expect(diff.unchangedCount == 2)
        #expect(diff.counts == "")
    }

    @Test("a text that changed is one change, with the old and the new text")
    func textChanged() {
        let old = [item("not clicked", role: "StaticText", alias: 3, y: 300)]
        let new = [item("clicked 42", role: "StaticText", alias: 3, y: 300)]
        let diff = OutlineDiff.between(old: old, new: new)
        #expect(diff.counts == "~1")
        #expect(diff.lines() == ["~ @3  StaticText  \"clicked 42\"  \"not clicked\" -> \"clicked 42\""])
    }

    @Test("added and removed elements are listed with the new numbers")
    func addedAndRemoved() {
        let old = [item("Loading", role: "StaticText", alias: 1), item("Back", alias: 2, y: 800)]
        let new = [item("Done", alias: 1, y: 100, id: "done"), item("Back", alias: 2, y: 800)]
        let diff = OutlineDiff.between(old: old, new: new)
        #expect(diff.counts == "+1 -1")
        #expect(diff.unchangedCount == 1)
        #expect(diff.lines() == [
            "+ @1  Button  \"Done\"  (0,100 100x40)  #done",
            "- was @1  StaticText  \"Loading\"",
        ])
    }

    @Test("value, state and place changes are named")
    func valueStateFrame() {
        let old = [
            item("Name", role: "TextField", alias: 1, value: ""),
            item("Wi-Fi", role: "Switch", alias: 2, y: 50, states: ["unchecked"]),
            item("Save", alias: 3, y: 100),
        ]
        let new = [
            item("Name", role: "TextField", alias: 1, value: "Ada"),
            item("Wi-Fi", role: "Switch", alias: 2, y: 50, states: ["checked"]),
            item("Save", alias: 3, y: 400),
        ]
        let lines = OutlineDiff.between(old: old, new: new).lines()
        #expect(lines == [
            "~ @1  TextField  \"Name\"  value \"\" -> \"Ada\"",
            "~ @2  Switch  \"Wi-Fi\"  unchecked -> checked",
            "~ @3  Button  \"Save\"  moved (0,100 100x40) -> (0,400 100x40)",
        ])
    }

    @Test("an identifier pairs a renamed element before a label does")
    func identifierBeforeLabel() {
        let old = [item("Follow", alias: 1, id: "follow"), item("Following", role: "StaticText", alias: 2, y: 50)]
        let new = [item("Following", alias: 1, id: "follow"), item("Following", role: "StaticText", alias: 2, y: 50)]
        let diff = OutlineDiff.between(old: old, new: new)
        #expect(diff.counts == "~1")
        #expect(diff.lines() == ["~ @1  Button  \"Following\"  \"Follow\" -> \"Following\""])
    }

    @Test("of two elements with the same name, the nearer one is the counterpart")
    func nearestSameLabel() {
        let old = [item("Delete", alias: 1, y: 100), item("Delete", alias: 2, y: 200)]
        let new = [item("Delete", alias: 1, y: 110), item("Delete", alias: 2, y: 210)]
        let diff = OutlineDiff.between(old: old, new: new)
        #expect(diff.counts == "~2")
        #expect(diff.lines()[0].contains("moved (0,100 100x40) -> (0,110 100x40)"))
        #expect(diff.lines()[1].contains("moved (0,200 100x40) -> (0,210 100x40)"))
    }

    @Test("a new screen is cut at the limit and says how much is missing")
    func limit() {
        let new = (0..<40).map { item("Row \($0)", alias: $0 + 1, y: $0 * 40) }
        let diff = OutlineDiff.between(old: [item("Old", role: "StaticText", alias: 1, y: 9000)], new: new)
        let lines = diff.lines(limit: 30)
        #expect(lines.count == 31)
        #expect(lines.last == "… 11 more changes not shown; run `sim-use ui` for the whole screen")
        #expect(diff.counts == "+40 -1")
    }

    @Test("a row inserted at the top: the elements below it are known under their old numbers")
    func keptNumbers() {
        let old = [item("Save", alias: 1), item("Delete", alias: 2, y: 50), item("Share", alias: 3, y: 100)]
        let new = [
            item("New banner", role: "StaticText", alias: 1, y: 900),
            item("Save", alias: 2), item("Delete", alias: 3, y: 50), item("Share", alias: 4, y: 100),
        ]
        let diff = OutlineDiff.between(old: old, new: new)
        #expect(diff.counts == "+1")
        #expect(diff.kept == [2: 1, 3: 2, 4: 3])
        // Printed under the numbers the caller chose for the new read.
        #expect(diff.numbered([1: 4, 2: 1, 3: 2, 4: 3]).lines().first?.hasPrefix("+ @4  StaticText  \"New banner\"") == true)
    }

    @Test("every element that stayed is paired with its old number, also when two swap")
    func keptNumbersInParts() {
        let old = [item("A", alias: 1), item("B", alias: 2, y: 50), item("C", alias: 3, y: 100), item("D", alias: 4, y: 150)]
        let new = [item("A", alias: 1), item("C", alias: 2, y: 100), item("D", alias: 3, y: 150)]
        let diff = OutlineDiff.between(old: old, new: new)
        #expect(diff.lines() == ["- was @2  Button  \"B\""])
        #expect(diff.kept == [1: 1, 2: 3, 3: 4])

        let swapped = OutlineDiff.between(
            old: [item("A", alias: 1, id: "a"), item("B", alias: 2, y: 50, id: "b")],
            new: [item("B", alias: 1, y: 50, id: "b"), item("A", alias: 2, id: "a")]
        )
        #expect(swapped.kept == [1: 2, 2: 1])
    }

    @Test("an element with another identifier is another element, also at the same place or with the same text")
    func otherIdentifierIsNotThePair() {
        let atPlace = OutlineDiff.between(
            old: [item("Save", alias: 1, id: "save")],
            new: [item("Delete", alias: 1, id: "delete")]
        )
        #expect(atPlace.counts == "+1 -1")
        #expect(atPlace.kept.isEmpty)

        let sameText = OutlineDiff.between(
            old: [item("Open", alias: 1, id: "first")],
            new: [item("Open", alias: 1, y: 50, id: "second")]
        )
        #expect(sameText.counts == "+1 -1")
        #expect(sameText.kept.isEmpty)
    }

    @Test("rows that share an identifier are paired by their text, not by their order")
    func sharedIdentifier() {
        let old = [item("Alice", alias: 1, id: "row"), item("Bob", alias: 2, y: 50, id: "row")]
        let new = [item("Bob", alias: 1, id: "row"), item("Alice", alias: 2, y: 50, id: "row")]
        let diff = OutlineDiff.between(old: old, new: new)
        // Bob is first now and was @2.
        #expect(diff.kept == [1: 2, 2: 1])
        #expect(diff.counts == "~2")
    }

    @Test("a row that replaced another one with the same identifier is a new row, at another place and at the same one")
    func replacedRowWithSharedIdentifier() {
        let old = [item("Alice", alias: 1, y: 100, id: "row"), item("Bob", alias: 2, y: 200, id: "row")]
        for y in [300, 200] {
            let new = [item("Alice", alias: 1, y: 100, id: "row"), item("Carol", alias: 2, y: y, id: "row")]
            let diff = OutlineDiff.between(old: old, new: new)
            #expect(diff.counts == "+1 -1", "y=\(y)")
            // Alice keeps her number, and Carol does not get the one of Bob.
            #expect(diff.kept == [1: 1], "y=\(y)")
        }
    }

    @Test("quotes and line breaks in a label stay on one line")
    func escaping() {
        let diff = OutlineDiff.between(old: [], new: [item("Say \"hi\"\nnow", alias: 1)])
        #expect(diff.lines() == ["+ @1  Button  \"Say \\\"hi\\\" now\"  (0,0 100x40)"])
    }

    @Test("the cached read keeps no value, only whether it changed")
    func cachedBaseline() throws {
        let field = Outline.Entry(
            aliases: Outline.Aliases(at: 2), role: "TextField", label: "Name",
            frame: Outline.Frame(x: 10, y: 20, width: 101, height: 41), region: Outline.Region(kind: "content"),
            // iOS repeats the value as a state tag.
            states: ["focused", "value=\"secret-old\""], value: "secret-old"
        )
        let outline = Outline(text: "", entries: [field], lists: [], screen: Outline.Frame(x: 0, y: 0, width: 400, height: 800), appLabel: "App")
        let payload = OutlineCache.makePayload(outline: outline, udid: "u")
        let stored = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
        #expect(!stored.contains("secret-old"))

        let cached = payload.entries.map(OutlineDiff.Item.init)
        // The frame comes back from the stored centre and size.
        #expect(cached[0].frame == field.frame)
        #expect(OutlineDiff.between(old: cached, new: [OutlineDiff.Item(field)]).isEmpty)

        let edited = Outline.Entry(
            aliases: Outline.Aliases(at: 2), role: "TextField", label: "Name",
            frame: field.frame, region: Outline.Region(kind: "content"), states: ["focused", "value=\"new\""], value: "new"
        )
        let diff = OutlineDiff.between(old: cached, new: [OutlineDiff.Item(edited)])
        #expect(diff.lines() == ["~ @2  TextField  \"Name\"  value now \"new\""])        // A new element prints its value once.
        let added = OutlineDiff.between(old: [], new: [OutlineDiff.Item(edited)])
        #expect(added.lines().first?.components(separatedBy: "value=").count == 2)
    }
}
