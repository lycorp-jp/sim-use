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

/// A web page that another process draws. WebKit answers a hit-test on an
/// empty place with the nearest link.
@MainActor
private final class FakePage {
    static let pid = 2
    static let points = stride(from: 63, through: 800, by: 40).map { CGPoint(x: 240, y: $0) }

    /// One link every 40 points. The first one is under the status bar.
    var links = (0..<20).map { CGRect(x: 51, y: 34 + $0 * 40, width: $0 == 0 ? 60 : 44 + $0 % 3, height: 20) }
    var covered: Set<Int> = []
    var flatLinks = false
    var missingEdge = false
    var webContent = true
    var coveredEdge = false
    /// The page scrolls a little before each of these probes.
    var movingProbes = 0..<0
    private(set) var reads = 0
    private(set) var published: [CGRect] = []
    /// Added to each reported frame, as in a scene with its own space.
    var reportedOffset: CGFloat = 0
    private(set) var probePoints: [CGPoint] = []
    var extraProbes: Int { probePoints.count - (flatLinks ? 1 : Self.points.count) }

    private func hit(_ point: CGPoint) -> [String: Any]? {
        if movingProbes.contains(probePoints.count) { links = links.map { $0.offsetBy(dx: 0, dy: -0.01) } }
        probePoints.append(point)
        if missingEdge, point.x < 24 || point.x > FakeScreen.display.width - 24 {
            guard coveredEdge else { return nil }
            return FakeScreen.node(.init(pid: 3, label: "cover", area: .zero, frame: FakeScreen.display))
        }
        if point.y < 62 {
            return FakeScreen.node(.init(pid: 3, label: "clock", area: .zero, frame: CGRect(x: 0, y: 0, width: 402, height: 62)))
        }
        if let index = covered.first(where: { links[$0].contains(point) }) {
            return FakeScreen.node(.init(pid: Self.pid, label: "floating", area: .zero, frame: links[index].insetBy(dx: -100, dy: -5)))
        }
        func distance(_ frame: CGRect) -> CGFloat {
            max(frame.minY - point.y, 0, point.y - frame.maxY)
        }
        let index = links.indices.min { distance(links[$0]) < distance(links[$1]) }!
        var node = FakeScreen.node(.init(
            pid: Self.pid, label: "Link \(index)", area: .zero, frame: links[index].offsetBy(dx: 0, dy: reportedOffset), role: "AXLink"))
        if webContent { node["traits"] = ["WebContent", "Link"] }
        return node
    }

    /// The advisory of one read. Nil when the frames stay.
    func read() async throws -> CommandAdvisory.Kind? {
        let flat = flatLinks ? Self.points.dropFirst().compactMap { hit($0) } : []
        let points = flatLinks ? Array(Self.points.prefix(1)) : Self.points
        var root = try #require((FakeScreen().tree as? [[String: Any]])?.first)
        if flatLinks { root["children"] = flat }
        probePoints = []
        let result = try await RemoteFrameCorrector.recover(in: [root] as NSArray, display: FakeScreen.display, probe: { self.hit($0) }) { _, probe in
            self.reads += 1
            var nodes = flat
            for point in points { if let node = try await probe(point) { nodes.append(node) } }
            return nodes as NSArray
        }
        let nodes = try #require(result.tree as? [[String: Any]])
        #expect(nodes.allSatisfy { ($0["frame"] == nil) == (result.advisory != nil) })
        published = nodes.compactMap(CollapsedChildrenRecovery.rect(of:))
        return result.advisory?.kind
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

    @Test("A scrolled web page keeps its frames when its smallest link is under the status bar")
    func webLinkUnderStatusBar() async throws {
        let page = FakePage()
        // The link at the top is the smallest one, and a hit-test at its frame finds the clock.
        page.links[0].size.width = 40
        #expect(try await page.read() == nil)
        #expect(page.extraProbes == 1 + 1 + 3 * 2)
    }

    @Test("A web page that moves during the read is read once more")
    func movingWebPage() async throws {
        let page = FakePage()
        page.movingProbes = 0..<(FakePage.points.count + 1)
        #expect(try await page.read() == nil)
        // One probe fails, one finds the movement, then the read and its check.
        #expect(page.extraProbes == 2 + FakePage.points.count + 2)
        #expect(page.published.allSatisfy(page.links.contains), "a frame is from before the movement")
    }

    @Test("A web page that does not stop has unknown places, and is not read a third time")
    func endlessMovement() async throws {
        let page = FakePage()
        page.movingProbes = 0..<10_000
        #expect(try await page.read() == .remoteFramesUnknown)
        #expect(page.reads == 2)
    }

    @Test("The first web link that fits is enough, for two more probes")
    func webPageAtRest() async throws {
        let page = FakePage()
        #expect(try await page.read() == nil)
        #expect(page.extraProbes == 2)
    }

    @Test("Wide links cannot hide a horizontal offset of the remote scene", arguments: [40, 80])
    func horizontalOffset(narrowWidth: Int) async throws {
        try await checkScene(dx: 30, dy: 0, widths: [narrowWidth, 100, 100], sampleRoot: true)
    }

    @Test("A link sampled inside both frames must not hide an offset")
    func overlap() async throws {
        try await checkScene(dx: 30, dy: 0, widths: [80, 100, 100, 40])
    }

    @Test("A shifted page is corrected or loses its frames", arguments: [-30, -8, -4, 0, 4, 8, 30], [-14, -5, 0, 5, 14])
    func shiftedLinks(dx: Int, dy: Int) async throws {
        guard dx != 0 || dy != 0 else { return }
        for widths in [[80, 100, 100], [40, 100, 100], [96, 140, 124, 40]] {
            try await checkScene(dx: dx, dy: dy, widths: widths, requireCorrection: false)
        }
    }

    private func checkScene(dx: Int, dy: Int, widths: [Int], sampleRoot: Bool = false, requireCorrection: Bool = true) async throws {
        let screen = FakeScreen()
        let root = CGRect(x: dx < 0 ? 62 : 0, y: dy == 0 ? 0 : 40, width: 340, height: dy == 0 ? 874 : 794)
        func moved(_ frame: CGRect) -> CGRect { frame.offsetBy(dx: CGFloat(dx), dy: CGFloat(dy)) }
        screen.controls = [.init(pid: 2, label: "page", area: moved(root), frame: root, role: "AXGroup")]
        var points: [CGPoint] = []
        for (index, width) in widths.enumerated() {
            let frame = CGRect(x: dx < 0 ? 402 - width : 0, y: (index + 1) * 100, width: width, height: 20)
            screen.controls.append(.init(pid: 2, label: "Link \(index)", area: moved(frame), frame: frame, role: "AXLink"))
            // Sample the fourth link in the overlap, the others outside the reported frame.
            let x: Int
            if dx == 0 { x = width / 2 }
            else if index == 3 { x = (width + abs(dx)) / 2 }
            else { x = width + min(abs(dx) - 1, index == 0 ? 15 : 12) }
            let y = 110 + index * 100 + dy + (abs(dy) == 5 ? dy.signum() * 8 : 0)
            let point = CGPoint(x: dx < 0 ? 402 - x : x, y: y)
            points.insert(point, at: index == 3 ? 0 : points.count)
        }
        // Without a direct hit on the scene root, only the offset search sees it.
        if sampleRoot { points.insert(CGPoint(x: 200, y: 450), at: 0) }
        let result = try await RemoteFrameCorrector.recover(in: FakeScreen().tree, display: FakeScreen.display, probe: { point in
            guard var hit = screen.hit(point) else { return nil }
            if hit["role"] as? String == "AXLink" { hit["traits"] = ["WebContent", "Link"] }
            return hit
        }) { _, probe in
            var hits: [[String: Any]] = []
            for point in points { hits.append(try #require(try await probe(point))) }
            return hits as NSArray
        }
        let hits = try #require(result.tree as? [[String: Any]])
        if !requireCorrection, result.advisory?.kind == .remoteFramesUnknown {
            #expect(hits.allSatisfy { $0["frame"] == nil })
            return
        }
        #expect(result.advisory == nil)
        let expected = screen.controls.dropFirst().map(\.area).sorted { $0.minY < $1.minY }
        let actual = hits.dropFirst(sampleRoot ? 1 : 0).compactMap(CollapsedChildrenRecovery.rect).sorted { $0.minY < $1.minY }
        #expect(actual.count == expected.count)
        // The display limits are one point inside the screen.
        #expect(zip(actual, expected).allSatisfy { abs($0.minX - $1.minX) <= 1 && abs($0.minY - $1.minY) <= 1 })
    }

    @Test("A failed centre check rules out the inset even when other links fit", arguments: [0, 2])
    func missingCentre(index: Int) async throws {
        let page = FakePage()
        page.missingEdge = true
        page.links = (0..<5).map { CGRect(x: 0, y: 64 + $0 * 40, width: 80 + $0, height: 20) }
        page.covered = [index]
        #expect(try await page.read() == .remoteFramesUnknown)
    }

    @Test("One link at the edge does not hide the other links or start an offset search")
    func mixedMargins() async throws {
        let page = FakePage()
        page.missingEdge = true
        page.links = (0..<20).map { index in
            CGRect(x: index == 3 ? 0 : 50, y: 54 + 40 * index, width: index == 3 ? 60 : 90, height: 20)
        }
        #expect(try await page.read() == nil)
        #expect(page.published.count == FakePage.points.count)
        #expect(page.probePoints.count == 28)
    }

    @Test("A missing hit near a display edge does not hide the links", arguments: [false, true], [0, 4, 21])
    func edgeLinks(right: Bool, margin: Int) async throws {
        let page = FakePage()
        page.links = page.links.map { frame in
            let width = frame.width + 40
            let x = right ? FakeScreen.display.width - width - CGFloat(margin) : CGFloat(margin)
            return CGRect(x: x, y: frame.minY + 20, width: width, height: frame.height)
        }
        page.missingEdge = true
        #expect(try await page.read() == nil)
        #expect(!page.published.isEmpty)
        // The offset search must reach the display edge before the first inset.
        let edge = try #require(page.probePoints.firstIndex { $0.x == 1 })
        let centres = page.links.map { CGPoint(x: $0.midX, y: $0.midY) }
        let inset = try #require(page.probePoints.firstIndex { centres.contains($0) })
        #expect(edge < inset)
        #expect(page.probePoints.count - inset <= 1 + 4 * 3)
        // Include the 19 grid probes and the original checks. On the right,
        // each of the six links needs both corners before the inset check.
        #expect(page.probePoints.count <= (right ? 76 : 70))

        page.reportedOffset = 18
        #expect(try await page.read() == .remoteFramesUnknown)
        page.reportedOffset = 0
        page.coveredEdge = true
        #expect(try await page.read() == .remoteFramesUnknown)
        page.coveredEdge = false
        page.webContent = false
        #expect(try await page.read() == .remoteFramesUnknown)
        page.webContent = true
        page.links = Array(page.links.prefix(2))
        #expect(try await page.read() == .remoteFramesUnknown)
    }

    @Test("One grid hit can be checked against other links in a flat remote tree")
    func sparseHits() async throws {
        let page = FakePage()
        page.flatLinks = true
        page.missingEdge = true
        page.links = page.links.map { CGRect(x: 4, y: $0.minY + 20, width: $0.width + 40, height: $0.height) }
        #expect(try await page.read() == nil)
        page.covered = Set(1..<20)
        #expect(try await page.read() == .remoteFramesUnknown)
    }

    @Test("One link that fits by chance does not prove that the frames are right")
    func oneFitIsNotEnough() async throws {
        let page = FakePage()
        page.links = Array(page.links.prefix(2))
        page.links[0].size.width = 40
        // The clock hides the first link. The second is the nearest one to its
        // wrong frame, and the middle of that frame is outside the link.
        page.reportedOffset = 18
        #expect(try await page.read() == .remoteFramesUnknown)
    }

    @Test("A point query gives no old frame when the moved element is not found again", arguments: [false, true])
    func pointQueryLosesMovedElement(found: Bool) async throws {
        let frame = CGRect(x: 51, y: 100, width: 44, height: 20)
        func link(_ y: CGFloat) -> [String: Any] {
            FakeScreen.node(.init(pid: 2, label: "Link", area: .zero, frame: frame.offsetBy(dx: 0, dy: y), role: "AXLink"))
        }
        var probes = 0
        let point = CGPoint(x: 240, y: 110)
        let result = await RemoteFrameCorrector.correct(link(0), at: point, tree: FakeScreen().tree, display: FakeScreen.display) { _ in
            probes += 1
            return probes <= 2 || found ? link(-30) : nil
        }
        #expect(CollapsedChildrenRecovery.rect(of: result.hit) == (found ? frame.offsetBy(dx: 0, dy: -30) : nil))
        #expect((result.advisory?.kind == .remoteFramesUnknown) == !found)
    }

    @Test("Most of the checked links must fit, and a covered one alone does not count")
    func coveredWebLinks() async throws {
        let page = FakePage()
        page.links[4].size.width = 40
        page.covered = [4]
        #expect(try await page.read() == nil)
        // The frames of all links are wrong by the same distance.
        page.covered = []
        page.reportedOffset = 200
        #expect(try await page.read() == .remoteFramesUnknown)
        // 14 as before the other links were checked, and at most 3 for each
        // of these 5 and 1 for the first.
        #expect(page.extraProbes <= 14 + 5 * 3 + 1)
    }

    @Test("Controls lose their frames when the place of the sheet is unknown")
    func unknownPlace() async throws {
        let screen = FakeScreen()
        screen.addSheetWithCoveredSides()
        #expect(try await screen.recover().isEmpty)
        #expect(screen.unplaced.contains("Copy"))
        #expect(screen.advisory?.kind == .remoteFramesUnknown)
    }

    /// The signal icon on the inner display of an iPhone Duo in landscape. Its frame is in portrait space.
    private func readIcon(
        label: Any = NSNull(), value: Any = NSNull(), role: String = "AXGenericElement", size: CGSize = CGSize(width: 6.7, height: 23.7)
    ) async throws -> RemoteFrameCorrector.Result {
        let display = CGRect(x: 0, y: 0, width: 951, height: 669)
        let app = FakeScreen.node(.init(pid: 1, label: "App", area: display, frame: display, role: "AXApplication"))
        var icon = FakeScreen.node(.init(pid: 3, label: "", area: .zero, frame: CGRect(origin: CGPoint(x: 91.7, y: 36), size: size), role: role))
        icon["AXLabel"] = label
        icon["AXValue"] = value
        icon["AXUniqueId"] = "STUIStatusBarCombined.cellularPrimary"
        let area = CGRect(x: 891.3, y: 91.7, width: 23.7, height: 6.7)
        return try await RemoteFrameCorrector.recover(
            in: [app] as NSArray, display: display, probe: { area.contains($0) ? icon : app }
        ) { _, probe in
            var root = app
            root["children"] = [try #require(try await probe(CGPoint(x: 913.25, y: 92.75)))]
            return [root] as NSArray
        }
    }

    @Test("A small icon without a name loses its frame without a note")
    func unnamedIcon() async throws {
        let result = try await readIcon()
        let root = try #require((result.tree as? [[String: Any]])?.first)
        let icon = try #require((root["children"] as? [[String: Any]])?.first)
        #expect(icon["frame"] == nil)
        #expect(result.advisory == nil)
        // The other checks of the read can go on: all frames that are left are right.
        #expect(!result.hasMovedFrames)
    }

    @Test("Another element that loses its frame gives the note")
    func namedElement() async throws {
        for result in [try await readIcon(label: "Wi-Fi"), try await readIcon(value: "3 bars"), try await readIcon(value: 3), try await readIcon(role: "AXButton"),
                       try await readIcon(role: "AXGroup"), try await readIcon(size: CGSize(width: 300, height: 20))] {
            #expect(result.advisory?.kind == .remoteFramesUnknown)
            #expect(result.hasMovedFrames)
        }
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
