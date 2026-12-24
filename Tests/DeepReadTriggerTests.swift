// SPDX-License-Identifier: Apache-2.0
import Foundation
@testable import iOSSimBackend
import Testing

/// The signs in the recorded structure of 43 screens. `scenes.json` has roles,
/// traits and frames only; each name in it is replaced with "x".
@Suite("Deep read — signs in the normal tree")
struct DeepReadTriggerTests {
    private struct Scene {
        let signals: [String]
        let tree: [[String: Any]]
    }

    private static func scenes() throws -> [String: Scene] {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/deep-read/scenes", withExtension: "json"))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [String: Any]])
        return try json.mapValues { scene in
            Scene(signals: try #require(scene["signals"] as? [String]), tree: try #require(scene["tree"] as? [[String: Any]]))
        }
    }

    private func signals(_ roots: [[String: Any]]) -> [String] { DeepReadTrigger.signals(in: roots).map(\.rawValue) }

    @Test("each recorded screen has the signs that it had when the rules were made")
    func recordedScreens() throws {
        let scenes = try Self.scenes()
        #expect(scenes.count == 43)
        for (name, scene) in scenes.sorted(by: { $0.key < $1.key }) {
            let found = signals(scene.tree)
            #expect(found == scene.signals, "\(name): \(scene.signals) → \(found)")
        }
        #expect(scenes.values.count { !$0.signals.isEmpty } == 10)
    }

    private func button(_ x: Double, _ y: Double, _ width: Double, _ height: Double, traits: [String] = []) -> [String: Any] {
        ["role": "AXButton", "traits": traits, "frame": ["x": x, "y": y, "width": width, "height": height]]
    }

    private func calendar(columns: Int = 7, rows: Int = 2) -> [[String: Any]] {
        [button(20, 20, 280, 30, traits: ["Adjustable"])] + (0..<rows).flatMap { row in
            (0..<columns).map { button(20 + 40 * Double($0), 75 + 40 * Double(row), 38, 39) }
        }
    }

    @Test("a date picker is an adjustable button above two full rows of seven")
    func date() {
        #expect(signals(calendar()) == ["date"])
        #expect(signals(calendar().dropLast()) == [])
        #expect(signals(Array(calendar().dropFirst())) == [])
        #expect(signals(calendar(columns: 6, rows: 4)) == [])
        // Rows above the button, or beside it, are not its grid.
        #expect(signals([button(20, 300, 280, 30, traits: ["Adjustable"])] + calendar().dropFirst()) == [])
        #expect(signals([button(320, 20, 280, 30, traits: ["Adjustable"])] + calendar().dropFirst()) == [])
        #expect(signals([button(20, 20, 0, 0, traits: ["Adjustable"])] + calendar().dropFirst()) == [])
    }

    @Test("a map is found by its trait and not by a name")
    func map() {
        #expect(signals([["traits": ["Scrollable", "Map"]]]) == ["map"])
        #expect(signals([["role": "AXApplication", "AXLabel": "Map", "AXUniqueId": "Map"]]) == [])
    }

    @Test("a segmented control counts only when it has no segments")
    func tab() {
        #expect(signals([["role": "AXTabGroup", "children": [[String: Any]]()]]) == ["tab"])
        #expect(signals([["role": "AXTabGroup", "children": [["role": "AXRadioButton"]]]]) == [])
    }

    @Test("an element without a role counts only with a name and without children")
    func generic() {
        #expect(signals([["role": "AXGenericElement", "AXLabel": "x"]]) == ["generic"])
        #expect(signals([["role": "AXGenericElement", "AXLabel": " \n"], ["role": "AXGenericElement"]]) == [])
        #expect(signals([["role": "AXGenericElement", "AXLabel": "x", "children": [["role": "AXButton"]]]]) == [])
    }

    @Test("a name of zero-width spaces is no name, and one of a separator character is")
    func genericInvisibleName() {
        #expect(signals([["role": "AXGenericElement", "AXLabel": "\u{200B}"]]) == [])
        #expect(signals([["role": "AXGenericElement", "AXLabel": "\u{1C}"]]) == ["generic"])
    }

    @Test("the map of an iPad is an empty scrollable group together with a search field")
    func fallback() {
        let group: [String: Any] = ["role": "AXGroup", "traits": ["Scrollable"]], search: [String: Any] = ["traits": ["SearchField"]]
        #expect(signals([group, search]) == ["fallback"])
        #expect(signals([group]) == [])
        #expect(signals([search]) == [])
        var full = group
        full["children"] = [search]
        #expect(signals([full]) == [])
    }

    @Test("the signs come in a fixed order")
    func order() {
        let all = [["traits": ["Map", "SearchField"]], ["role": "AXGroup", "traits": ["Scrollable"]],
                   ["role": "AXGenericElement", "AXLabel": "x"], ["role": "AXTabGroup"]] as [[String: Any]] + calendar()
        #expect(signals(all) == ["map", "date", "tab", "generic", "fallback"])
    }
}
