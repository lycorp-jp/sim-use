// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

/// A screen of controls. A control reports `frame`, but a hit-test finds it at `area`.
@MainActor
private final class FakeScreen {
    struct Control {
        let pid: Int
        let label: String
        let area: CGRect
        let frame: CGRect
        var role = "AXButton"
    }

    static let display = CGRect(x: 0, y: 0, width: 402, height: 874)
    static let appPid = 1
    static let sheetPid = 2

    var controls: [Control] = [
        Control(pid: appPid, label: "dismiss popup", area: display, frame: display, role: "AXGroup")
    ]
    private(set) var probes = 0

    /// A share sheet whose controls report frames in the space of the sheet.
    func addSheet(at area: CGRect, size: CGSize? = nil, origin: CGPoint? = nil) {
        let origin = origin ?? area.origin
        let own = CGRect(origin: .zero, size: size ?? area.size)
        controls.append(Control(pid: Self.sheetPid, label: "", area: area, frame: own, role: "AXGroup"))
        for (label, frame) in [("Reminders", CGRect(x: 20, y: 108, width: 82, height: 120)), ("Copy", CGRect(x: 20, y: 230, width: 82, height: 134))] {
            controls.append(Control(pid: Self.sheetPid, label: label, area: frame.offsetBy(dx: origin.x, dy: origin.y), frame: frame))
        }
    }

    /// The app covers both sides of the sheet, so its edges do not show.
    func addSheetWithCoveredSides() {
        addSheet(at: CGRect(x: 9, y: 501, width: 384, height: 364))
        for x in [0.0, 377.0] {
            let bar = CGRect(x: x, y: 480, width: 25, height: 394)
            controls.append(Control(pid: Self.appPid, label: "bar", area: bar, frame: bar))
        }
    }

    func hit(_ point: CGPoint) -> [String: Any]? {
        probes += 1
        return controls.last { $0.area.contains(point) }.map(Self.node)
    }

    static func node(_ control: Control) -> [String: Any] {
        let f = control.frame
        return [
            "role": control.role, "AXLabel": control.label, "pid": control.pid,
            "AXFrame": NSStringFromRect(f),
            "frame": ["x": f.minX, "y": f.minY, "width": f.width, "height": f.height] as [String: Any],
            "activation_point": ["x": f.midX, "y": f.midY] as [String: Any],
        ]
    }

    var tree: AnyObject {
        var app = Self.node(Control(pid: Self.appPid, label: "App", area: Self.display, frame: Self.display, role: "AXApplication"))
        var group = Self.node(controls[0])
        group["children"] = [[String: Any]]()
        app["children"] = [group]
        return [app] as NSArray
    }

    private(set) var advisory: CommandAdvisory?
    private(set) var unplaced: Set<String> = []

    func recover() async throws -> [String: CGRect] {
        let result = try await RemoteFrameCorrector.recover(in: tree, display: Self.display, probe: { self.hit($0) }) { info, probe in
            try await CollapsedChildrenRecovery.recover(in: info, probe: probe, logger: SimUseLogger())
        }
        advisory = result.advisory
        var frames: [String: CGRect] = [:]
        var stack = try #require(result.tree as? [[String: Any]])
        while let node = stack.popLast() {
            stack += node["children"] as? [[String: Any]] ?? []
            guard let pid = node["pid"] as? Int, pid != Self.appPid else { continue }
            let label = node["AXLabel"] as? String ?? ""
            if node["frame"] == nil { unplaced.insert(label) }
            if let rect = CollapsedChildrenRecovery.rect(of: node) {
                #expect(NSRectFromString(node["AXFrame"] as? String ?? "") == rect)
                #expect(frames.updateValue(rect, forKey: label) == nil, "\(label) is in the tree two times")
                // The activation point moves with the frame.
                let point = node["activation_point"] as? [String: Any]
                #expect((point?["x"] as? NSNumber)?.doubleValue == Double(rect.midX), "activation point of \(label)")
                #expect((point?["y"] as? NSNumber)?.doubleValue == Double(rect.midY), "activation point of \(label)")
            }
        }
        return frames
    }
}

@Suite("Remote frame correction")
@MainActor
struct RemoteFrameCorrectorTests {
    @Test("Controls of a remote sheet get their place on the screen")
    func bottomSheet() async throws {
        let screen = FakeScreen()
        screen.addSheet(at: CGRect(x: 9, y: 501, width: 384, height: 364))
        let frames = try await screen.recover()
        #expect(frames["Reminders"] == CGRect(x: 29, y: 609, width: 82, height: 120))
        #expect(frames["Copy"] == CGRect(x: 29, y: 731, width: 82, height: 134))
        #expect(frames[""] == CGRect(x: 9, y: 501, width: 384, height: 364))
    }

    @Test("The placeholder of a missing activation point does not move with the frame")
    func placeholderActivationPoint() throws {
        let local = CGRect(x: 0, y: 0, width: 100, height: 44)
        var node: [String: Any] = [
            "AXFrame": NSStringFromRect(local),
            "frame": ["x": 0.0, "y": 0.0, "width": 100.0, "height": 44.0] as [String: Any],
            "activation_point": ["x": 0.0, "y": 0.0] as [String: Any],
        ]
        var moved = RemoteFrameCorrector.moved(node, by: CGVector(dx: 9, dy: 501))
        #expect(CollapsedChildrenRecovery.rect(of: moved) == CGRect(x: 9, y: 501, width: 100, height: 44))
        #expect(moved["activation_point"] == nil)
        node["activation_point"] = ["x": 80.0, "y": 22.0] as [String: Any]
        moved = RemoteFrameCorrector.moved(node, by: CGVector(dx: 9, dy: 501))
        let point = moved["activation_point"] as? [String: Any]
        #expect((point?["x"] as? NSNumber)?.doubleValue == 89)
        #expect((point?["y"] as? NSNumber)?.doubleValue == 523)
    }

    @Test("A popover arrow does not move the controls", arguments: [true, false])
    func popoverArrow(arrowOnTop: Bool) async throws {
        // The remote scene is 13 pt taller than the body, and only the arrow
        // of the popover fills that band.
        let screen = FakeScreen()
        let body = CGRect(x: 19, y: arrowOnTop ? 214 : 201, width: 375, height: 363)
        let scene = CGSize(width: 375, height: 376)
        screen.controls.append(.init(
            pid: FakeScreen.sheetPid, label: "", area: CGRect(x: 147, y: arrowOnTop ? 201 : 564, width: 26, height: 13),
            frame: CGRect(origin: .zero, size: scene), role: "AXGroup"))
        screen.addSheet(at: body, size: scene, origin: CGPoint(x: 19, y: 201))
        let frames = try await screen.recover()
        #expect(frames["Copy"] == CGRect(x: 39, y: 431, width: 82, height: 134))
    }

    @Test("A sheet that continues below the screen uses its top edge")
    func clippedSheet() async throws {
        let screen = FakeScreen()
        screen.addSheet(at: CGRect(x: 9, y: 460, width: 384, height: 500))
        let frames = try await screen.recover()
        #expect(frames["Copy"] == CGRect(x: 29, y: 690, width: 82, height: 134))
    }

    @Test("A clipped sheet with a covered top edge has an unknown place")
    func clippedSheetWithCoveredEdge() async throws {
        let screen = FakeScreen()
        screen.addSheet(at: CGRect(x: 9, y: 460, width: 384, height: 500))
        let bar = CGRect(x: 0, y: 460, width: 402, height: 30)
        screen.controls.append(.init(pid: FakeScreen.appPid, label: "bar", area: bar, frame: bar))
        #expect(try await screen.recover().isEmpty)
        #expect(screen.unplaced.contains("Copy"))
        #expect(screen.advisory?.kind == .remoteFramesUnknown)
        #expect(screen.advisory?.message.contains("sim-use screenshot --device <UDID> --json") == true)
        #expect(screen.advisory?.message.contains("only if `data.matchesUI` is true") == true)
    }

    /// The probes that the recovery needs when no frame is corrected.
    private func plainProbes(_ screen: FakeScreen) async throws -> Int {
        let plain = FakeScreen()
        plain.controls = screen.controls
        _ = try await CollapsedChildrenRecovery.recover(in: plain.tree, probe: { plain.hit($0) }, logger: SimUseLogger())
        return plain.probes
    }

    @Test("A remote picker with correct frames stays, with no more probes")
    func correctRemoteFrames() async throws {
        let screen = FakeScreen()
        var expected: [String: CGRect] = [:]
        for (label, frame) in [("Cancel", CGRect(x: 16, y: 20, width: 100, height: 44)), ("Search", CGRect(x: 20, y: 100, width: 362, height: 44)),
                               ("Recents", CGRect(x: 30, y: 780, width: 110, height: 60))] {
            screen.controls.append(.init(pid: 3, label: label, area: frame, frame: frame))
            expected[label] = frame
        }
        let found = try await screen.recover()
        #expect(found == expected)
        #expect(try await screen.probes == plainProbes(screen))
        #expect(screen.advisory == nil)
    }

    @Test("A frame that is only smaller than the touch area stays, for two more probes")
    func largeTouchArea() async throws {
        let screen = FakeScreen()
        let frame = CGRect(x: 150, y: 700, width: 100, height: 20)
        screen.controls.append(.init(pid: 3, label: "banner", area: CGRect(x: 100, y: 600, width: 200, height: 200), frame: frame))
        #expect(try await screen.recover() == ["banner": frame])
        #expect(try await screen.probes == plainProbes(screen) + 2)
    }

    @Test("Controls lose their frames when the place of the sheet is unknown")
    func unknownPlace() async throws {
        let screen = FakeScreen()
        screen.addSheetWithCoveredSides()
        #expect(try await screen.recover().isEmpty)
        #expect(screen.unplaced.contains("Copy"))
        #expect(screen.advisory?.kind == .remoteFramesUnknown)
    }

    @Test("A point query gets the place on the screen")
    func pointQuery() async throws {
        let screen = FakeScreen()
        screen.addSheet(at: CGRect(x: 9, y: 501, width: 384, height: 364))
        let result = try await query(screen)
        #expect(CollapsedChildrenRecovery.rect(of: result.hit) == CGRect(x: 29, y: 731, width: 82, height: 134))
        #expect(result.advisory == nil)
    }

    @Test("A rounded sheet needs a clear middle to recover its actions", arguments: [false, true])
    func roundedCorners(covered: Bool) async throws {
        let screen = FakeScreen()
        screen.addSheet(at: CGRect(x: 9, y: 426, width: 384, height: 364))
        // At the query height each edge is inset by 3.5 points. The arrow
        // search probes four points farther out, beyond even the full width.
        for x in [0.0, 389.5] {
            let corner = CGRect(x: x, y: 770, width: 12.5, height: 20)
            screen.controls.append(.init(pid: FakeScreen.appPid, label: "corner", area: corner, frame: corner))
        }
        if covered {
            let cover = CGRect(x: 195, y: 602, width: 12, height: 12)
            screen.controls.append(.init(pid: FakeScreen.appPid, label: "cover", area: cover, frame: cover))
        }
        let result = try await query(screen)
        if covered {
            #expect(result.hit["frame"] == nil)
            #expect(result.advisory?.kind == .remoteFramesUnknown)
        } else {
            #expect(CollapsedChildrenRecovery.rect(of: result.hit) == CGRect(x: 29, y: 656, width: 82, height: 134))
            #expect(result.advisory == nil)
        }
    }

    @Test("A point query gives no frame when the place of the sheet is unknown")
    func pointQueryWithUnknownPlace() async throws {
        let screen = FakeScreen()
        screen.addSheetWithCoveredSides()
        let result = try await query(screen)
        #expect(result.hit["AXLabel"] as? String == "Copy")
        #expect(result.hit["frame"] == nil)
        #expect(result.hit["AXFrame"] == nil)
        #expect(result.advisory?.kind == .remoteFramesUnknown)
    }

    private func query(_ screen: FakeScreen) async throws -> (hit: [String: Any], advisory: CommandAdvisory?) {
        let point = CGPoint(x: 70, y: 780)
        let hit = try #require(screen.hit(point))
        return await RemoteFrameCorrector.correct(hit, at: point, tree: screen.tree, display: FakeScreen.display) { screen.hit($0) }
    }
}

@Suite("Paste in a remote page with unknown placement")
@MainActor
struct UnplacedWebFieldTests {
    private let field = CGRect(x: 31, y: 238, width: 162, height: 32)

    private func read(forPaste: Bool, change: String = "") async throws -> (frame: CGRect?, probes: [CGPoint]) {
        let screen = FakeScreen()
        let sample = CGPoint(x: 80, y: 240)
        var editor = FakeScreen.node(.init(pid: 2, label: "Message", area: field, frame: field, role: "AXTextField"))
        editor["traits"] = ["WebContent", "TextEntry", "IsEditing"]
        // A different control in the same process fails the placement check.
        let wrong = FakeScreen.node(.init(pid: 2, label: "Other", area: .zero, frame: CGRect(x: 240, y: 300, width: 50, height: 20)))
        var points: [CGPoint] = []
        let result = try await RemoteFrameCorrector.recover(in: screen.tree, display: FakeScreen.display, verifyWebFocus: forPaste, probe: { point in
            points.append(point)
            if point == CGPoint(x: 40, y: 40) { return wrong }
            guard self.field.contains(point) else { return nil }
            var hit = editor
            if point == CGPoint(x: self.field.midX, y: self.field.midY) {
                switch change {
                case "pid": hit["pid"] = 3
                case "focus": hit["traits"] = ["WebContent", "TextEntry"]
                case "label": hit["AXLabel"] = "Search"
                case "covered": return nil
                case "value": hit["AXValue"] = "Edited"
                case "id": hit["AXUniqueId"] = "Search"
                case "moved": hit["frame"] = ["x": 31, "y": 390, "width": 162, "height": 32]
                default: break
                }
            }
            return hit
        }) { _, probe in
            let other = try await probe(CGPoint(x: 40, y: 40))
            let current = try await probe(sample)
            var nodes = [try #require(other), try #require(current)]
            if change == "multiple" { nodes.append(editor) }
            return nodes as NSArray
        }
        let nodes = try #require(result.tree as? [[String: Any]])
        #expect(result.advisory?.kind == .remoteFramesUnknown)
        #expect(nodes[0]["frame"] == nil)
        return (CollapsedChildrenRecovery.rect(of: nodes[1]), points)
    }

    @Test("Only Paste verifies the current web field, with three additional point queries")
    func currentFrame() async throws {
        let normal = try await read(forPaste: false)
        let paste = try await read(forPaste: true)
        #expect(normal.frame == nil)
        #expect(paste.frame == field)
        #expect(paste.probes.count == normal.probes.count + 3)
        #expect(paste.probes.last == CGPoint(x: field.midX, y: field.midY))
    }

    @Test("Do not use a field that changed or cannot be identified", arguments: ["pid", "focus", "label", "covered", "multiple", "value", "id", "moved"])
    func unverifiable(_ change: String) async throws {
        let result = try await read(forPaste: true, change: change)
        #expect(result.frame == nil)
    }
}
