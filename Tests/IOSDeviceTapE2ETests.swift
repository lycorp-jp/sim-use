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
