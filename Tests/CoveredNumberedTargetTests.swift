// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
@testable import SimUseCore
import Foundation
import Testing

/// `tap @N` when the centre of the target belongs to another control.
@Suite("Numbered target under another control")
@MainActor
struct CoveredNumberedTargetTests {
    private struct Node {
        var type: String
        var label = ""
        var value: String?
        var id: String?
        var frame: (x: Double, y: Double, width: Double, height: Double)
        var activation: (x: Double, y: Double)?
        var children: [Node] = []

        var json: [String: Any] {
            var json: [String: Any] = [
                "type": type, "AXLabel": label, "pid": 999_999, "children": children.map(\.json),
                "frame": ["x": frame.x, "y": frame.y, "width": frame.width, "height": frame.height],
            ]
            json["AXValue"] = value
            json["AXUniqueId"] = id
            json["activation_point"] = activation.map { ["x": $0.x, "y": $0.y] }
            return json
        }
    }

    /// `point` is where the tap goes.
    private typealias Outcome = (point: (x: Int, y: Int), advisory: CommandAdvisory?, reads: Int)

    private func result(_ nodes: [Node]) throws -> AccessibilityFetcher.FetchResult {
        .init(data: try JSONSerialization.data(withJSONObject: nodes.map(\.json)), calibration: nil)
    }

    /// Taps the element `name` of `cached`. `hit` gets a touch at its centre.
    private func tap(_ name: String, in cached: [Node], live: [Node]? = nil, hit: Node,
                     touch: AccessibilityTargetResolver.TouchPolicy = .activation) async throws -> Outcome {
        func screen(_ nodes: [Node]) throws -> AccessibilityFetcher.FetchResult {
            try result([Node(type: "Application", label: "App", frame: (0, 0, 744, 1133), children: nodes)])
        }
        let udid = "00000000-0000-0000-0000-000000000000"
        let (outline, app, pid) = IOSSimDescribeUICommand.render(try screen(cached), udid: udid)
        let payload = OutlineCache.makePayload(outline: outline, udid: udid, appPackage: app, processID: pid)
        let entry = try #require(payload.entries.first { $0.label == name })
        var reads = 0
        let (match, _, advisory) = try await IOSSimTapCommand.verifiedTarget(entry, cached: payload, touch: touch) { point in
            reads += 1
            return try point == nil ? screen(live ?? cached) : result([hit])
        }
        let point = touch == .activation ? (match.touchX, match.touchY) : (match.x, match.y)
        return (point, advisory, reads)
    }

    // Glyphon on an iPhone 17 Pro: the list goes on behind the floating tab bar.
    private let hoard = Node(type: "RadioButton", label: "Hoard", id: "square.grid.2x2", frame: (154, 795, 94, 54))
    private var tabBar: Node {
        Node(type: "Group", frame: (64, 795, 274, 54), children: [
            Node(type: "RadioButton", label: "Oracle", frame: (64, 795, 90, 54)), hoard,
            Node(type: "RadioButton", label: "Grimoire", frame: (248, 795, 90, 54)),
        ])
    }

    @Test("A row behind a tab bar is refused, with the name of the control in front of it")
    func tabBarOverRow() async throws {
        let row = Node(type: "Button", label: "star.rectangle", frame: (141, 760, 120, 72))
        let error = await #expect(throws: CoveredTargetError.self) { try await tap("star.rectangle", in: [row, tabBar], hit: hoard) }
        let message = try #require(error?.errorDescription)
        #expect(message.contains(#"RadioButton "Hoard" (154,795 94x54)"#))
        #expect(message.contains("(201,796)"))
        #expect(error?.hint?.contains("sim-use ui") == true)
    }

    @Test("A bar is in front also when the target is larger than the one tab that gets the touch")
    func tabInsideLargeCell() async {
        let cell = Node(type: "Button", label: "star", frame: (110, 789, 181, 62))
        await #expect(throws: CoveredTargetError.self) { try await tap("star", in: [cell, tabBar], hit: hoard) }
    }

    // The header of a date picker: a hit-test on a button in it returns the header.
    @Test("A button that a deep read put in a control gets its tap, and is refused behind a bar")
    func partOfAControl() async throws {
        let next = Node(type: "Button", label: "Next Month", frame: (334, 780, 43, 38))
        let month = Node(type: "Button", label: "Month", value: "July 2026", frame: (31, 780, 340, 38), children: [next])
        let (point, advisory, _) = try await tap("Next Month", in: [month], hit: month)
        #expect(point == (355, 799))
        #expect(advisory == nil)
        await #expect(throws: CoveredTargetError.self) { try await tap("Next Month", in: [month, tabBar], hit: hoard) }
    }

    @Test("A button in a control is refused behind another control with the name of that control", arguments: [true, false])
    func partBehindSameName(isBelowOwner: Bool) async {
        let next = Node(type: "Button", label: "Next", frame: (200, 100, 40, 40))
        let back = Node(type: "Button", label: "Month", id: "back", frame: (10, 100, 300, 40), children: isBelowOwner ? [next] : [])
        let front = Node(type: "Button", label: "Month", id: "front", frame: (60, 100, 300, 40))
        let screen = [back, front] + (isBelowOwner ? [] : [next])
        await #expect(throws: CoveredTargetError.self) { try await tap("Next", in: screen, hit: front) }
    }

    @Test("A field behind an input suggestion is refused")
    func suggestionOverField() async {
        let suggestion = Node(type: "Button", label: "demo.invalid", id: "demo.invalid", frame: (120, 457, 270.5, 41))
        let bar = Node(type: "Group", frame: (120, 457, 541, 41), children: [
            suggestion, Node(type: "Button", label: "demo", frame: (390.5, 457, 270.5, 41)),
        ])
        let port = Node(type: "TextField", value: "7880", frame: (118, 486, 508, 22))
        await #expect(throws: CoveredTargetError.self) { try await tap("7880", in: [port, bar], hit: suggestion) }
    }

    @Test("A button in the middle of a row gets the tap, and the result says so")
    func buttonInsideRow() async throws {
        let play = Node(type: "Button", label: "Play", frame: (180, 110, 40, 40))
        let child = Node(type: "Cell", label: "Song", frame: (0, 100, 400, 60), children: [play])
        let outcome = try await tap("Song", in: [child], hit: play)
        #expect(outcome.point == (200, 130))
        #expect(outcome.advisory?.kind == .innerControlTapped)
        #expect(outcome.advisory?.message.contains(#"Button "Play""#) == true)

        // The same row in a tree that has no parent for the button.
        let sibling = Node(type: "Cell", label: "Song", frame: (0, 100, 400, 60))
        #expect(try await tap("Song", in: [sibling, play], hit: play).advisory?.kind == .innerControlTapped)
    }

    @Test("A container of the target is not in front of it")
    func containerOfTarget() async throws {
        let text = Node(type: "StaticText", label: "Title", frame: (20, 110, 100, 20))
        let cell = Node(type: "Cell", label: "Row", frame: (0, 100, 400, 60), children: [text])
        let outcome = try await tap("Title", in: [cell], hit: cell)
        #expect(outcome.point == (70, 120))
        #expect(outcome.advisory == nil)
    }

    @Test("Text in front of the target, and a control with the same name, change nothing")
    func harmlessHits() async throws {
        let row = Node(type: "Button", label: "Save", frame: (0, 100, 400, 60))
        let text = Node(type: "StaticText", label: "Hint", frame: (150, 90, 300, 80))
        #expect(try await tap("Save", in: [row, text], hit: text).advisory == nil)
        let twin = Node(type: "Link", label: "Save", frame: (150, 90, 300, 80))
        #expect(try await tap("Save", in: [row, twin], hit: twin).advisory == nil)
    }

    @Test("A target that moved, or a control that left, is not a covered target")
    func screenMoved() async throws {
        let row = Node(type: "Button", label: "star.rectangle", frame: (141, 760, 120, 72))
        var moved = row
        moved.frame.y = 400
        #expect(try await tap("star.rectangle", in: [row, tabBar], live: [moved, tabBar], hit: hoard).point == (201, 436))
        #expect(try await tap("star.rectangle", in: [row, tabBar], live: [row], hit: hoard).point == (201, 796))
    }

    @Test("A target that now takes its touch outside its centre is judged by that point")
    func activationPointMoved() async throws {
        let row = Node(type: "Button", label: "star.rectangle", frame: (141, 760, 120, 72))
        var live = row
        live.activation = (201, 770)
        let outcome = try await tap("star.rectangle", in: [row, tabBar], live: [live, tabBar], hit: hoard)
        #expect(outcome.point == (201, 770))
        #expect(outcome.advisory == nil)
        // A long press goes to the centre.
        await #expect(throws: CoveredTargetError.self) {
            try await tap("star.rectangle", in: [row, tabBar], live: [live, tabBar], hit: hoard, touch: .center)
        }

        let play = Node(type: "Button", label: "Play", frame: (180, 110, 40, 40))
        let song = Node(type: "Cell", label: "Song", frame: (0, 100, 400, 60))
        var moved = song
        moved.activation = (20, 130)
        #expect(try await tap("Song", in: [song, play], live: [moved, play], hit: play).advisory == nil)
    }

    @Test("The check makes no request of its own")
    func requests() async throws {
        let row = Node(type: "Button", label: "Save", frame: (0, 100, 400, 60))
        #expect(try await tap("Save", in: [row], hit: row).reads == 1)
        let play = Node(type: "Button", label: "Play", frame: (180, 110, 40, 40))
        #expect(try await tap("Save", in: [row, play], hit: play).reads == 2)
    }
}
