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

    // MARK: Parts that the device does not name

    /// Touches `name` where the device finds the first of `front` that is at the point.
    private func touched(_ name: String, in children: String, front: [String]) async throws -> (point: CoordinatePair, advisory: CommandAdvisory?) {
        let tree = #"[{"pid":100,"type":"Application","AXLabel":"Shop","frame":{"x":0,"y":0,"width":400,"height":800},"children":["# + children + "]}]"
        let all = try roots(tree).flatMap { $0.flattened() }
        let found = try TouchTarget(roots: roots(tree), query: .id(name), targeting: TapTargetingOptions.parse([]))
        let (target, advisory) = try await found.confirmed { point in
            front.lazy.compactMap { id in all.first { $0.AXUniqueId == id } }.first {
                guard let frame = $0.frame else { return false }
                return point.x >= frame.x && point.x <= frame.x + frame.width && point.y >= frame.y && point.y <= frame.y + frame.height
            }
        }
        return (target.point, advisory)
    }

    private func node(_ id: String, _ type: String, _ traits: [String], label: String? = nil, _ frame: [Int], pid: Int = 100) -> String {
        """
        {"pid":\(pid),"type":"\(type)","AXUniqueId":"\(id)","AXLabel":"\(label ?? id)","enabled":true,"children":[],"traits":\(traits),
         "frame":{"x":\(frame[0]),"y":\(frame[1]),"width":\(frame[2]),"height":\(frame[3])}}
        """
    }

    @Test("a button in a search bar is touched, and one behind another large element is not")
    func searchBar() async throws {
        let button = node("clear", "Button", ["Button"], [348, 71, 20, 20])
        for trait in ["SearchField", "TextEntry"] {
            let bar = node("bar", "GenericElement", [trait], [47, 62, 331, 39])
            let (point, advisory) = try await touched("clear", in: "\(bar),\(button)", front: ["bar", "clear"])
            #expect(point == CoordinatePair(x: 358, y: 81))
            #expect(advisory?.kind == .outerControlAtPoint)
            #expect(advisory?.message.contains(#"GenericElement "bar""#) == true)
        }
        for front in [
            node("bar", "GenericElement", ["Button"], [47, 62, 331, 39]),
            node("bar", "GenericElement", ["SearchField"], [47, 75, 331, 39]),
            node("bar", "GenericElement", ["SearchField"], [47, 62, 331, 39], pid: 101),
        ] {
            await #expect(throws: TouchTargetError.self) { try await touched("clear", in: "\(front),\(button)", front: ["bar", "clear"]) }
        }
        let text = node("clear", "StaticText", ["StaticText"], [348, 71, 20, 20])
        let bar = node("bar", "GenericElement", ["SearchField"], [47, 62, 331, 39])
        await #expect(throws: TouchTargetError.self) { try await touched("clear", in: "\(bar),\(text)", front: ["bar", "clear"]) }
    }

    @Test("a web checkbox is touched on its box, or on its own text", arguments: ["CheckBox", "RadioButton"])
    func webCheckbox(type: String) async throws {
        let web = "WebContent"
        let box = node("box", type, [web], label: "I agree to the terms now", [28, 206, 222, 19])
        let text = node("text", "StaticText", [web], label: "I agree to the", [48, 206, 172, 19])
        let link = node("link", "Link", [web], label: "terms", [48, 206, 172, 19])
        for (part, id) in [(text, "text"), (link, "link")] {
            #expect(try await touched("box", in: "\(box),\(part)", front: [id, "box"]).point == CoordinatePair(x: 37.5, y: 215.5))
        }
        // A page can hide the box and draw its own.
        let all = node("text", "StaticText", [web], label: "I agree to the terms now", [28, 206, 223, 19])
        #expect(try await touched("box", in: "\(box),\(all)", front: ["text", "box"]).point == CoordinatePair(x: 139, y: 215.5))
        for front in [
            node("text", "StaticText", [web], label: "Cookies", [28, 206, 222, 19]),
            node("text", "StaticText", [web], label: "I agree to the terms now", [0, 200, 400, 60]),
            node("text", "Link", [web], label: "terms", [28, 206, 222, 19]),
        ] {
            await #expect(throws: TouchTargetError.self) { try await touched("box", in: "\(box),\(front)", front: ["text", "box"]) }
        }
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
