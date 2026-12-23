// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
@testable import iOSSimBackend
@testable import SimUseCore
import Foundation
import Testing

private func decodeTree(_ json: String) throws -> [AccessibilityElement] {
    try JSONDecoder().decode([AccessibilityElement].self, from: Data(json.utf8))
}

/// The Keyboard page of Settings on iOS 27.2: the switch rows report an
/// activation point on the switch, the other rows report their centre, and
/// a row off the screen reports (0, 0).
private let settingsTree = #"""
[
  {
    "type": "Application",
    "AXLabel": "Settings",
    "frame": { "x": 0, "y": 0, "width": 402, "height": 874 },
    "activation_point": { "x": 201, "y": 437 },
    "children": [
      { "type": "Button", "AXLabel": "Keyboards", "AXUniqueId": "keyboards",
        "frame": { "x": 16, "y": 134, "width": 370, "height": 53 },
        "activation_point": { "x": 201, "y": 160.33 } },
      { "type": "CheckBox", "AXLabel": "Haptics", "AXUniqueId": "haptics", "AXValue": "1",
        "frame": { "x": 36, "y": 483, "width": 330, "height": 28 },
        "activation_point": { "x": 336.5, "y": 497 } },
      { "type": "Button", "AXLabel": "Dictation", "AXUniqueId": "dictation",
        "frame": { "x": 16, "y": 800, "width": 370, "height": 53 },
        "activation_point": { "x": 0, "y": 0 } },
      { "type": "Button", "AXLabel": "Probed", "AXUniqueId": "probed",
        "frame": { "x": 16, "y": 600, "width": 100, "height": 40 } }
    ]
  }
]
"""#

@Suite("Activation point")
struct ActivationPointTests {
    private func entry(_ label: String) throws -> Outline.Entry {
        let outline = OutlineFormatter.render(tree: try decodeTree(settingsTree))
        return try #require(outline.entries.first { $0.label == label })
    }

    @Test("a switch row is touched on the switch")
    func switchRow() throws {
        #expect(try entry("Haptics").touch == Outline.Point(x: 337, y: 497))
    }

    @Test("an element that reports its centre has no separate touch point")
    func centre() throws {
        #expect(try entry("Keyboards").touch == nil)
    }

    @Test("a point outside the frame is ignored")
    func outside() throws {
        #expect(try entry("Dictation").touch == nil)
    }

    @Test("an element without the attribute keeps the centre")
    func absent() throws {
        #expect(try entry("Probed").touch == nil)
    }

    @Test("the cached entry taps the touch point and keeps the centre for the frame")
    func payload() throws {
        let outline = OutlineFormatter.render(tree: try decodeTree(settingsTree))
        let payload = OutlineCache.makePayload(outline: outline, udid: "TEST")
        let row = try #require(payload.entries.first { $0.label == "Haptics" })
        #expect(row.x == 201)
        #expect(row.y == 497)
        #expect(row.touchX == 337)
        #expect(row.touchY == 497)
        let plain = try #require(payload.entries.first { $0.label == "Keyboards" })
        #expect(plain.touchX == plain.x)
        #expect(plain.touchY == plain.y)
    }

    @Test("a cache file written before the field existed still decodes")
    func oldCache() throws {
        let old = #"{"aliases":{"at":1},"role":"Button","label":"OK","x":10,"y":20,"w":4,"h":6}"#
        let entry = try JSONDecoder().decode(OutlineCache.Payload.Entry.self, from: Data(old.utf8))
        #expect(entry.touch == nil)
        #expect(entry.touchX == 10)
    }

    @Test("a tap by label or id goes to the activation point")
    func resolver() throws {
        let roots = try decodeTree(settingsTree)
        let byLabel = try AccessibilityTargetResolver.resolveCenterPoint(roots: roots, query: .label("Haptics"))
        #expect(byLabel.x == 336.5)
        #expect(byLabel.y == 497)
        let byID = try AccessibilityTargetResolver.resolveCenterPoint(roots: roots, query: .id("dictation"))
        #expect(byID.x == 201)
        #expect(byID.y == 826.5)
    }

    @Test("a tap without a duration holds, and zero asks for the combined event")
    func hold() {
        #expect(IOSSimTapCommand.hold(for: nil) == 0.03)
        #expect(IOSSimTapCommand.hold(for: 0) == nil)
        #expect(IOSSimTapCommand.hold(for: 0.5) == 0.5)
    }

    @Test("the outline JSON has `touch` only where it differs from the centre")
    func json() throws {
        let data = try JSONEncoder().encode(try entry("Haptics"))
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains(#""touch":{"#))
        let plain = try #require(String(data: try JSONEncoder().encode(try entry("Keyboards")), encoding: .utf8))
        #expect(!plain.contains("touch"))
    }
}
