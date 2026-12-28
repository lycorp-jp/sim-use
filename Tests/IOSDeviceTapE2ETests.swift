// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

/// Taps elements by their name in the Playground, which records what it
/// really received. Needs a physical iPhone or iPad: `make e2e-device`.
@Suite("Physical device tap on an element", .serialized, .enabled(if: isDeviceE2EEnabled))
struct IOSDeviceTapE2ETests {
    typealias E2E = IOSDeviceE2E

    @Test("a tap reaches the element that it names", arguments: [
        ("keypad", "'#app-subtract'", "app-subtract"),
        ("sheet-keyboard", "--label Save", "sheet-save"),
        ("menu", "--label-contains uplic", "item-duplicate"),
        ("alert", "--label-regex '^Arch'", "item-archive"),
        ("popover", "--label Remove --element-type Button", "popover-remove"),
        ("dense-controls", "--value 0 --element-type CheckBox", "switch"),
    ])
    func names(scene: String, target: String, id: String) async throws {
        try await E2E.launch(scene)
        let before = try await E2E.received(scene)
        try await E2E.run("tap \(target)")
        try await E2E.waitUntil("\(id) receives the tap") { try await E2E.received(scene).count > before.count }
        #expect(try await E2E.received(scene).dropFirst(before.count) == [id])
    }

    @Test("a tap on a web checkbox with a text sets it, and one behind a banner is refused")
    func webCheckboxes() async throws {
        try await E2E.launch(web: """
        <meta name=viewport content='width=device-width'>
        <p><label><input type=checkbox> Plain</label>
        <p><label><input type=checkbox> I agree to the <a href='#x'>terms of use</a> now</label>
        <p><label><input type=checkbox style='opacity:0;position:absolute;width:1px;height:1px'>Own box</label>
        <p><label><input type=radio onchange="o.textContent='radio on'"> Small</label> <span id=o>radio off</span>
        <p style='position:relative'><label><input type=checkbox> Covered</label>
        <span style='position:absolute;left:0;top:-8px;background:silver;font-size:32px'>We use cookies</span>
        """, frame: [20, 120, 300, 300])
        try await E2E.waitUntil("the page appears") { try await E2E.run("ui").contains("Covered") }
        for name in ["Plain", "I agree to the terms of use now", "Own box"] {
            func line() async throws -> String {
                try #require(try await E2E.run("ui").split(separator: "\n").first { $0.contains(#"CheckBox  "\#(name)""#) }.map(String.init))
            }
            let before = try await line()
            #expect(before.contains("unchecked"))
            // By its number.
            try await E2E.run("tap '\(try #require(before.split(separator: " ").first))'")
            #expect(try await line().contains("selected"))
        }
        try await E2E.run("tap --label Small --element-type RadioButton")
        #expect(try await E2E.run("ui").contains("radio on"))
        #expect(try await E2E.refusal("tap --label Covered --element-type CheckBox").code == "target_not_at_point")
    }

    /// After the scroll, the bar covers the middle of a picture. An iPad shows more rows.
    @Test("an element behind a control is refused, and nothing is sent")
    func covered() async throws {
        let picture = E2E.isPad ? "#named-64" : "#cover-2"
        try await E2E.launch("images-scrolled")
        #expect(try await E2E.refusal("tap '\(picture)'").code == "target_not_at_point")
        // A touch at that point leaves the scene.
        #expect(try await E2E.run("ui").contains(picture))
    }

    @Test("a tap after a turn reaches the element", .needsTurnByCommand, arguments: IOSDeviceE2E.Orientation.turned)
    func turned(orientation: E2E.Orientation) async throws {
        try await E2E.launch()
        try await E2E.turn(to: orientation)
        try await E2E.expectTapOnButton()
        try await E2E.turn(to: .portrait)
    }
}
