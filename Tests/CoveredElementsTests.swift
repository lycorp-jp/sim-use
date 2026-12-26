// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

@Suite("Elements behind another control")
@MainActor
struct CoveredElementsTests {
    private let display = CGRect(x: 0, y: 0, width: 744, height: 1133)

    private func node(
        _ type: String, _ label: String = "", _ x: Double, _ y: Double, _ width: Double, _ height: Double,
        id: String? = nil, value: String? = nil, traits: [String] = [], activation: (Double, Double)? = nil, _ children: [[String: Any]] = []
    ) -> [String: Any] {
        var node: [String: Any] = [
            "type": type, "role": "AX\(type)", "AXLabel": label, "traits": traits, "children": children,
            "frame": ["x": x, "y": y, "width": width, "height": height],
        ]
        node["AXUniqueId"] = id
        node["AXValue"] = value
        node["activation_point"] = activation.map { ["x": $0.0, "y": $0.1] }
        return node
    }

    private func app(_ children: [[String: Any]]) -> [[String: Any]] {
        [node("Application", "App", 0, 0, 744, 1133, children)]
    }

    private func suspects(_ children: [[String: Any]], keyboard: CGRect? = nil) -> [String?] {
        CoveredElements.suspects(in: app(children), display: display, keyboard: keyboard).map(\.element.label)
    }

    /// The floating tab bar of Glyphon on an iPhone 17 Pro.
    private var tabBar: [String: Any] {
        node("Group", "", 68, 795, 266, 54, [
            node("RadioButton", "Oracle", 68, 795, 94, 54), node("RadioButton", "Hoard", 154, 795, 94, 54),
            node("RadioButton", "Grimoire", 240, 795, 94, 54),
        ])
    }

    @Test("a cell behind a tab bar is covered, also when it is larger than one tab")
    func tabBarOverCells() throws {
        let cells = [
            node("Button", "star", 16, 660, 118, 87), node("Button", "star.fill", 16, 753, 118, 87),
            node("Button", "star.rectangle", 110, 753, 181, 87),
        ]
        let found = CoveredElements.suspects(in: app(cells + [tabBar]), display: display)
        // The tabs are in the frames of the cells too. The cells are only partly behind the bar.
        #expect(found.prefix(2).map(\.element.label) == ["star.fill", "star.rectangle"])
        #expect(found.prefix(2).map(\.point) == [CGPoint(x: 75, y: 796.5), CGPoint(x: 200.5, y: 796.5)])

        // The hit-test decides: the first cell gets its touch, and the second does not.
        let hoard = CutOffElements.Element(frame: CGRect(x: 154, y: 795, width: 94, height: 54), label: "Hoard", identifier: nil)
        let covered = try CoveredElements.confirm(found) { point in
            point.x < 100 ? found[0].element : hoard
        }
        #expect(covered.map(\.label) == ["star.rectangle"])
    }

    @Test("a hit on something that is not one of the covers keeps the element")
    func otherHit() throws {
        let found = CoveredElements.suspects(in: app([node("Button", "star", 110, 753, 181, 87), tabBar]), display: display)
        let other = CutOffElements.Element(frame: CGRect(x: 0, y: 0, width: 744, height: 1133), label: "App", identifier: nil)
        #expect(try CoveredElements.confirm(found) { _ in other }.isEmpty)
        #expect(try CoveredElements.confirm(found) { _ in nil }.isEmpty)
    }

    @Test("an ancestor, a descendant and a button inside a row are not covers")
    func partsOfARow() throws {
        let play = node("Button", "Play", 180, 110, 40, 40)
        #expect(suspects([node("Cell", "", 0, 100, 400, 60, [node("StaticText", "Song", 180, 110, 40, 40)])]).isEmpty)
        #expect(suspects([node("Cell", "Song", 0, 100, 400, 60, [play])]).isEmpty)
        // Without a parent for the button, only the button is checked, and it gets its own touch.
        let song = node("Cell", "Song", 0, 100, 400, 60)
        for rows in [[song, play], [song, node("Group", "", 170, 105, 60, 50, [play])]] {
            let found = CoveredElements.suspects(in: app(rows), display: display)
            #expect(found.map(\.element.label) == ["Play"])
            #expect(try CoveredElements.confirm(found) { _ in found[0].element }.isEmpty)
        }
    }

    @Test("text, and a control with the same name, are not covers")
    func harmless() {
        #expect(suspects([node("Button", "Save", 0, 100, 400, 60), node("StaticText", "Hint", 0, 90, 900, 80)]).isEmpty)
        #expect(suspects([node("StaticText", "Save", 0, 100, 400, 60), node("Button", "Save", 0, 90, 900, 80)]).isEmpty)
    }

    @Test("rows with buttons of their own do not use up the limit")
    func order() {
        let rows = (0..<20).flatMap { [node("Cell", "Row \($0)", 0, Double($0) * 30, 400, 30), node("Button", "Like \($0)", 350, Double($0) * 30, 30, 30)] }
        let found = suspects(rows + [node("Button", "star.fill", 16, 753, 118, 87), tabBar])
        #expect(found.count == CoveredElements.limit)
        #expect(found.first == "star.fill")
    }

    @Test("the point that a tap touches counts, not always the centre")
    func activationPoint() {
        let bar = node("Button", "Bar", 150, 80, 500, 100)
        #expect(suspects([node("Cell", "Wi-Fi", 0, 100, 400, 60, activation: (30, 130)), bar]).isEmpty)
        #expect(suspects([node("Cell", "Wi-Fi", 0, 100, 400, 60, activation: (380, 130)), bar]) == ["Wi-Fi"])
        // An element off the screen reports (0, 0).
        #expect(suspects([node("Cell", "Wi-Fi", 0, 100, 400, 60, activation: (0, 0)), bar]) == ["Wi-Fi"])
    }

    @Test("a field behind an input suggestion is covered, and the suggestions stay")
    func suggestions() {
        // Prowl Mirror on an iPad mini, with only the bar of a hardware keyboard.
        let candidate = ["AutoCorrectCandidate", "KeyboardKey"]
        let bar = [
            node("Group", "", 120, 457, 541, 41, [
                node("Button", "demo.invalid", 120, 457, 270.5, 41, traits: candidate),
                node("Button", "demo", 390.5, 457, 270.5, 41, traits: candidate),
            ]),
            node("Button", "More suggestions", 661, 455, 45, 45),
        ]
        let port = node("TextField", "Port", 118, 486, 508, 22, value: "7880")
        #expect(suspects([port] + bar) == ["Port"])

        // The last suggestion and "More suggestions" overlap, on an iPhone Duo and on an iPad.
        #expect(suspects([
            node("Button", "我们", 410, 373, 59, 45, traits: ["AutoCorrectCandidate"]), node("Button", "More suggestions", 421, 377, 45, 45),
        ]).isEmpty)
        #expect(suspects([
            node("Button", "一", 512, 799, 60, 55, traits: ["AutoCorrectCandidate"]), node("Button", "More suggestions", 537, 799, 55, 55),
        ]).isEmpty)
    }

    @Test("the software keyboard is not checked, but a control that sticks out of its area is")
    func keyboard() {
        let area = CGRect(x: 0, y: 640, width: 400, height: 300)
        let key = node("Button", "g", 150, 690, 60, 60, traits: ["KeyboardKey"])
        #expect(suspects([node("Button", "Below", 100, 700, 120, 40), key], keyboard: area).isEmpty)
        #expect(suspects([node("Button", "Tall", 170, 600, 30, 240), key], keyboard: area) == ["Tall"])
        #expect(suspects([key, node("Button", "h", 160, 690, 60, 60, traits: ["KeyboardKey"])]).isEmpty)
    }

    @Test("elements that are off the screen, without a name, or already found are left out")
    func notSuspects() {
        let bar = node("Button", "Bar", 0, 90, 744, 2000)
        #expect(suspects([node("StaticText", "Below", 0, 1200, 100, 20), node("Image", "", 0, 100, 100, 20), bar]).isEmpty)
        let row = node("Button", "Row", 0, 100, 100, 20)
        let known = CutOffElements.Element(frame: CGRect(x: 0, y: 100, width: 100, height: 20), label: "Row", identifier: nil)
        #expect(CoveredElements.suspects(in: app([row, bar]), except: [known], display: display).isEmpty)
    }

    @Test("a screen without an overlap asks nothing, and one read checks at most 8 elements")
    func requests() throws {
        let rows = (0..<30).map { node("Button", "Row \($0)", 0, Double($0) * 30, 400, 30) }
        var asked = 0
        let count: (CGPoint) throws -> CutOffElements.Element? = { _ in asked += 1; return nil }
        _ = try CoveredElements.confirm(CoveredElements.suspects(in: app(rows), display: display), hitTest: count)
        #expect(asked == 0)
        let cover = node("Button", "Cover", 100, 0, 600, 1000)
        _ = try CoveredElements.confirm(CoveredElements.suspects(in: app(rows + [cover]), display: display), hitTest: count)
        #expect(asked == CoveredElements.limit)
        #expect(CoveredElements.limit == 8)
    }

    // MARK: - Selectors

    private func element(_ label: String, id: String) throws -> AccessibilityElement {
        let json = try JSONSerialization.data(withJSONObject: node("Button", label, 110, 753, 181, 87, id: id))
        return try JSONDecoder().decode(AccessibilityElement.self, from: json)
    }

    private func resolve(
        _ query: AccessibilityQuery, waitTimeout: TimeInterval = 0, frame: [String] = [], copies: Int = 1,
        reads: [(listed: Bool, leftOut: Bool)]
    ) async throws -> (x: Double, y: Double) {
        let target = try element("star.rectangle", id: "star")
        let screen = try JSONDecoder().decode(
            AccessibilityElement.self, from: JSONSerialization.data(withJSONObject: node("Application", "App", 0, 0, 402, 874)))
        var reads = reads
        return try await AccessibilityPoller.resolveWithPollingHIDTarget(
            query: query, simulatorUDID: "U", waitTimeout: waitTimeout, pollInterval: 0.01,
            frameFilter: try .init(specs: frame),
            screenProvider: { _ in
                let read = reads.count > 1 ? reads.removeFirst() : reads[0]
                return .init(roots: [screen] + (read.listed ? [target] : []), calibration: nil,
                             leftOut: read.leftOut ? Array(repeating: target, count: copies) : [])
            },
            logger: SimUseLogger()).ui
    }

    @Test("a selector for a covered element says so, by label and by id")
    func selectors() async throws {
        for query in [AccessibilityQuery.label("star.rectangle"), .id("star"), .labelContains("rectangle")] {
            let error = await #expect(throws: ElementResolutionError.self) { try await resolve(query, reads: [(false, true)]) }
            #expect(error?.errorDescription?.contains("is behind another control") == true)
            #expect(error?.hint?.contains("Scroll") == true)
        }
        let missing = await #expect(throws: ElementResolutionError.self) { try await resolve(.label("moon"), reads: [(false, true)]) }
        #expect(missing?.errorDescription?.contains("No accessibility element matched") == true)
    }

    @Test("a relative --frame is measured against the screen, also for a covered element")
    func relativeFrame() async throws {
        // The element is at y 753 of 874, and is 87 high.
        for (frame, isCovered) in [("minY=0.8r", true), ("maxY=0.5r", false)] {
            let error = await #expect(throws: ElementResolutionError.self) {
                try await resolve(.label("star.rectangle"), frame: [frame], reads: [(false, true)])
            }
            #expect(error?.errorDescription?.contains("is behind another control") == isCovered, "\(frame)")
        }
    }

    @Test("several covered elements with the same name are covered, not missing")
    func coveredNamesakes() async throws {
        let error = await #expect(throws: ElementResolutionError.self) {
            try await resolve(.label("star.rectangle"), copies: 2, reads: [(false, true)])
        }
        #expect(error?.errorDescription?.contains("is behind another control") == true)
    }

    @Test("a wait goes on until the element comes out")
    func waiting() async throws {
        // The last read ends the wait. The limit is only for a busy machine, where one pause can take many seconds.
        let point = try await resolve(.id("star"), waitTimeout: 600, reads: [(false, true), (false, true), (true, false)])
        #expect(point == (200.5, 796.5))
    }
}
