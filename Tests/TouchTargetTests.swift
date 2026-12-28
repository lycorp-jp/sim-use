// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
@testable import iOSSimBackend
import SimUseCore
import Testing

@Suite("Target of a touch on a physical device")
struct TouchTargetTests {
    private static let tree = """
    [{"pid":100,"type":"Application","AXLabel":"Shop","frame":{"x":0,"y":0,"width":400,"height":800},"children":[
      {"pid":100,"type":"Button","AXLabel":"Buy","AXUniqueId":"buy","enabled":true,"frame":{"x":10,"y":200,"width":80,"height":40},"children":[]},
      {"pid":100,"type":"Group","AXLabel":"Row","AXUniqueId":"row","enabled":true,"frame":{"x":0,"y":300,"width":400,"height":60},"children":[
        {"pid":100,"type":"StaticText","AXLabel":"Total","frame":{"x":100,"y":310,"width":200,"height":40},"children":[]},
        {"pid":100,"type":"Button","AXLabel":"Info","frame":{"x":190,"y":320,"width":20,"height":20},"children":[]}]},
      {"pid":100,"type":"CheckBox","AXLabel":"Gift","AXValue":"0","AXUniqueId":"gift","enabled":true,"frame":{"x":0,"y":400,"width":400,"height":60},
       "activation_point":{"x":370,"y":430},"children":[]},
      {"pid":100,"type":"Button","AXLabel":"Last","AXUniqueId":"last","enabled":true,"frame":{"x":10,"y":790,"width":80,"height":40},"children":[]}]}]
    """

    private func target(_ query: AccessibilityQuery, frame: [String] = []) throws -> TouchTarget {
        let targeting = try TapTargetingOptions.parse(frame.flatMap { ["--frame", $0] })
        return try TouchTarget(
            roots: JSONDecoder().decode([AccessibilityElement].self, from: Data(Self.tree.utf8)), query: query, targeting: targeting)
    }

    private func element(_ label: String, in tree: String = tree) throws -> AccessibilityElement {
        try #require(JSONDecoder().decode([AccessibilityElement].self, from: Data(tree.utf8))
            .flatMap { $0.flattened() }.first { $0.AXLabel == label })
    }

    @Test("the touch goes to the middle, or to the activation point of a row with a switch")
    func point() throws {
        #expect(try target(.id("buy")).point == CoordinatePair(x: 50, y: 220))
        #expect(try target(.value("0")).point == CoordinatePair(x: 370, y: 430))
        #expect(try target(.labelRegex(pattern: "^B"), frame: ["maxY=0.5r"]).element.AXLabel == "Buy")
        #expect(throws: ElementResolutionError.self) { try target(.id("buy"), frame: ["minY=0.5r"]) }
    }

    @Test("a point outside the screen is refused")
    func offScreen() {
        #expect { try target(.id("last")) } throws: {
            if case ElementResolutionError.offScreen = $0 { true } else { false }
        }
    }

    @Test("only the target or a part of it may be at the point")
    func check() throws {
        let buy = try target(.id("buy")), row = try target(.id("row"))
        #expect(try buy.check(hit: element("Buy")) == nil)
        #expect(try row.check(hit: element("Total")) == nil)
        #expect(try row.check(hit: element("Info"))?.kind == .innerControlTapped)
        for hit in [try element("Gift"), try element("Shop"), nil] {
            #expect { try buy.check(hit: hit) } throws: { ($0 as? TouchTargetError)?.code == "target_not_at_point" }
        }
        #expect(throws: TouchTargetError.self) { try target(.label("Info")).check(hit: element("Row")) }
    }

    // MARK: Numbers of the last read

    private func roots(_ tree: String) throws -> [AccessibilityElement] {
        try JSONDecoder().decode([AccessibilityElement].self, from: Data(tree.utf8))
    }

    /// Finds `label` of the last read on the screen `now`. `hit` is the label
    /// of what the device finds at each point; nil is the same label.
    private func numbered(
        _ label: String, now: String = tree, hit: String? = nil, touch: AccessibilityTargetResolver.TouchPolicy = .activation
    ) async throws -> (point: CoordinatePair, reads: Int) {
        let cached = OutlineCache.makePayload(outline: OutlineFormatter.render(tree: try roots(Self.tree)), udid: "device", processID: 100)
        let entry = try #require(cached.entries.first { $0.label == label })
        var reads = 0
        let (target, _) = try await TouchTarget.numbered(
            entry, in: cached, touch: touch,
            hitTest: { _ in try roots(now).flatMap { $0.flattened() }.first { $0.AXLabel == hit ?? label } },
            read: { reads += 1; return try roots(now) })
        return (target.point, reads)
    }

    @Test("an element that is still at its place needs no read of the screen")
    func numberAtItsPlace() async throws {
        let found = try await numbered("Buy")
        #expect(found.point == CoordinatePair(x: 50, y: 220))
        #expect(found.reads == 0)
    }

    @Test("an element that moved is followed, and one with a switch is touched there only by a tap")
    func numberMoved() async throws {
        let moved = Self.tree.replacingOccurrences(of: #""x":10,"y":200"#, with: #""x":10,"y":500"#)
        let found = try await numbered("Buy", now: moved)
        #expect(found.point == CoordinatePair(x: 50, y: 520))
        #expect(found.reads == 1)
        #expect(try await numbered("Gift").point == CoordinatePair(x: 370, y: 430))
        #expect(try await numbered("Gift", touch: .center).point == CoordinatePair(x: 200, y: 430))
    }

    @Test("a touch point that moved inside the element, or a web page, needs a read of the screen")
    func numberNotProved() async throws {
        let place = #""AXUniqueId":"buy","enabled":true,"#
        let moved = Self.tree.replacingOccurrences(of: place, with: place + #""activation_point":{"x":80,"y":220},"#)
        let found = try await numbered("Buy", now: moved)
        #expect(found.point == CoordinatePair(x: 80, y: 220))
        #expect(found.reads == 1)
        #expect(try await numbered("Buy", now: moved, touch: .center).reads == 0)
        let web = Self.tree.replacingOccurrences(of: place, with: place + #""traits":["Button","WebContent"],"#)
        #expect(try await numbered("Buy", now: web).reads == 1)
    }

    @Test("an element is not mistaken for its parent with the same role, name and frame")
    func numberInsideEqualParent() async throws {
        func tree(y: Int) -> String {
            func button(_ id: String, x: Int, _ children: String) -> String {
                """
                {"pid":100,"type":"Button","AXLabel":"Pay","AXUniqueId":"\(id)","enabled":true,
                 "frame":{"x":0,"y":\(y),"width":300,"height":60},"activation_point":{"x":\(x),"y":\(y + 30)},"children":[\(children)]}
                """
            }
            return """
            [{"pid":100,"type":"Application","AXLabel":"Shop","frame":{"x":0,"y":0,"width":400,"height":800},"children":[
              \(button("outer", x: 40, button("inner", x: 260, "")))]}]
            """
        }
        let cached = OutlineCache.makePayload(outline: OutlineFormatter.render(tree: try roots(tree(y: 100))), udid: "device", processID: 100)
        let entry = try #require(cached.entries.first { $0.uniqueId == "inner" })
        let now = try roots(tree(y: 200))
        let (target, advisory) = try await TouchTarget.numbered(
            entry, in: cached, touch: .activation,
            hitTest: { _ in now.flatMap { $0.flattened() }.first { $0.AXUniqueId == "inner" } }, read: { now })
        #expect(target.element.AXUniqueId == "inner")
        #expect(target.point == CoordinatePair(x: 260, y: 230))
        #expect(advisory == nil)
    }

    @Test("nothing is touched when the element or the app is another one")
    func numberRefused() async throws {
        let renamed = Self.tree.replacingOccurrences(of: #""AXLabel":"Buy""#, with: #""AXLabel":"Sold""#)
        await #expect(throws: AliasVerification.Failure.self) { try await numbered("Buy", now: renamed) }
        let restarted = Self.tree.replacingOccurrences(of: "\"pid\":100", with: "\"pid\":101")
        await #expect(throws: AliasVerification.Failure.self) { try await numbered("Buy", now: restarted) }
        await #expect(throws: TouchTargetError.self) { try await numbered("Buy", hit: "Gift") }
        await #expect(throws: OffScreenTargetError.self) { try await numbered("Last") }
    }

    @Test("an equal element of a different process is not the target")
    func process() throws {
        let other = Self.tree.replacingOccurrences(of: "\"pid\":100", with: "\"pid\":101")
        for (id, label) in [("gift", "Gift"), ("row", "Info")] {
            #expect { try target(.id(id)).check(hit: element(label, in: other)) } throws: { ($0 as? TouchTargetError)?.code == "target_not_at_point" }
        }
    }

    @Test("a value that selected the target must still be there")
    func value() throws {
        let changed = try element("Gift", in: Self.tree.replacingOccurrences(of: "\"AXValue\":\"0\"", with: "\"AXValue\":\"1\""))
        #expect(try target(.value("0")).check(hit: element("Gift")) == nil)
        #expect { try target(.value("0")).check(hit: changed) } throws: { ($0 as? TouchTargetError)?.code == "target_changed" }
        // A clock or a progress in the target does not matter for the others.
        #expect(try target(.id("gift")).check(hit: changed) == nil)
    }
}
