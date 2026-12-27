// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import SimUseCore
import Foundation
import Testing

@MainActor
@Suite("Web positions after a scroll")
struct WebLinkPlacementTests {
    private typealias Node = [String: Any]
    private let display = CGRect(x: 0, y: 0, width: 402, height: 874)

    private func page(height: CGFloat = 21.021, shift: CGFloat = 16, gap: CGFloat = 0) -> [Node] {
        let rows: [Node] = (0..<29).map { index in
            let top = 120 + CGFloat(index) * (height + gap) + shift
            let rect = CGRect(x: 42, y: top, width: 180, height: height)
            let role = index == 28 ? "Button" : "Link"
            return ["type": role, "role": "AX" + role, "AXLabel": "Row \(index)", "pid": Int32(2),
                    "frame": ["x": rect.minX, "y": top, "width": rect.width, "height": height],
                    "AXFrame": NSStringFromRect(rect), "traits": ["WebContent"],
                    "activation_point": ["x": rect.midX, "y": rect.midY]]
        }
        return [["pid": 1, "type": "Application", "children": rows]]
    }

    private func place(_ page: [Node], block: Bool = false) async throws -> (RemoteFrameCorrector.Result, [Node], Int) {
        let rows = try #require(page.first?["children"] as? [Node])
        var count = 0
        let result = try await RemoteFrameCorrector.recover(in: page as NSArray, display: display) { point in
            count += 1
            guard point.x >= 42, point.x < 222, point.y >= 120, !block || point.y < 440 else { return nil }
            let index = Int((point.y - 120) / 21)
            return rows.indices.contains(index) ? rows[index] : nil
        } recovery: { tree, _ in tree }
        let output = try #require((result.tree as? [Node])?.first?["children"] as? [Node])
        return (result, output, count)
    }

    @Test("A flat tree with no search gaps still needs a check. All web frames use the same transform.")
    func flatTree() async throws {
        let (_, rows, count) = try await place(page())
        #expect(count == 7)
        for i in [0, 15, 28] {
            let rect = try #require(CollapsedChildrenRecovery.rect(of: rows[i]))
            #expect(abs(rect.minY - (120 + CGFloat(i) * 21)) < 1)
            #expect(abs(rect.height - 21) < 0.01)
            #expect(NSRectFromString(try #require(rows[i]["AXFrame"] as? String)) == rect)
            if let point = rows[i]["activation_point"] as? [String: CGFloat], let y = point["y"] {
                #expect(abs(y - rect.midY) < 1)
            }
        }
    }

    @Test("Integer sizes, including 26.5 rounding to 22, cost no probes", arguments: [21.0, 22.0])
    func integerHeight(height: Double) async throws {
        let (result, rows, count) = try await place(page(height: height))
        #expect(count == 0)
        #expect(result.advisory == nil)
        #expect(CollapsedChildrenRecovery.rect(of: rows[0])?.minY == 136)
    }

    @Test("When the second boundary cannot be checked the outline keeps the original positions and warns")
    func conflict() async throws {
        let (result, rows, count) = try await place(page(), block: true)
        #expect(count > 0 && count <= 7)
        #expect(result.advisory?.message.contains("uncorrected") == true)
        #expect(rows.count == 29)
        #expect(CollapsedChildrenRecovery.rect(of: rows[0])?.minY == 136)
    }

    @Test("A centre match on an enlarged web link cannot authorize a numbered tap")
    func skipShortcut() async throws {
        let json = #"[{"type":"Application","pid":999999,"frame":{"x":0,"y":0,"width":402,"height":874},"children":[{"type":"Link","role":"AXLink","AXLabel":"Row 516","pid":2,"traits":["WebContent"],"frame":{"x":42,"y":450.837,"width":184,"height":21.021}}]}]"#
        let result = AccessibilityFetcher.FetchResult(data: Data(json.utf8), calibration: nil)
        let device = "00000000-0000-0000-0000-000000000000"
        let (outline, app, pid) = IOSSimDescribeUICommand.render(result, udid: device)
        let cached = OutlineCache.makePayload(outline: outline, udid: device, appPackage: app, processID: pid)
        let entry = try #require(cached.entries.first { $0.label == "Row 516" })
        var reads: [Bool] = []
        await #expect(throws: AliasVerification.Failure.self) {
            _ = try await IOSSimTapCommand.verifiedTarget(entry, cached: cached, touch: .center) { point in
                reads.append(point != nil)
                return point == nil ? AccessibilityFetcher.FetchResult(data: Data("[]".utf8), calibration: nil) : result
            }
        }
        #expect(reads == [true, false])
    }

    @Test("A failed whole-page check uses only the selected web element and verifies both sides")
    func localTarget() async throws {
        let tree = page(height: 21.042)
        let rows = try #require(tree.first?["children"] as? [Node])
        let data = try JSONSerialization.data(withJSONObject: rows)
        let targets = try JSONDecoder().decode([AccessibilityElement].self, from: data)
        var count = 0
        var covered = false
        let check = WebTargetCheck(pids: [2], display: display) { point in
            count += 1
            guard !covered else { return nil }
            let i = Int((point.y - 120) / 21)
            return rows.indices.contains(i) ? rows[i] : nil
        }
        let native = try JSONDecoder().decode(AccessibilityElement.self, from: Data(#"{"pid":1,"type":"Button"}"#.utf8))
        #expect(try await check.point(for: native) == nil)
        #expect(count == 0)
        let center = try #require(try await check.point(for: targets[10]))
        #expect(abs(center.y - 340.5) < 1)
        #expect(count <= 20)
        covered = true
        await #expect(throws: WebTargetCheck.Failure.self) { try await check.point(for: targets[10]) }
    }

    @Test("An enlarged link that fails the old corner check still reaches completion and stays in the list")
    func oldUnknown() async throws {
        let result = try await unknownPage()
        let out = try #require((result.tree as? [Node])?.first?["children"] as? [Node])
        #expect(!result.hasMovedFrames)
        #expect(out.allSatisfy { $0["frame"] != nil })
        #expect(result.advisory?.message.contains("uncorrected") == true)
    }

    private func unknownPage(extra: [Node] = []) async throws -> RemoteFrameCorrector.Result {
        var tree = page(height: 21.042, shift: 22, gap: 8)
        let rows = try #require(tree.first?["children"] as? [Node])
        tree[0]["children"] = Array(rows.prefix(8)) + extra
        return try await RemoteFrameCorrector.recover(
            in: tree as NSArray, display: display,
            probe: { point in
                guard point.x >= 42, point.x < 222, point.y >= 120 else { return nil }
                let i = Int((point.y - 120) / 29)
                return (0..<8).contains(i) ? rows[i] : nil
            }, recovery: { input, hit in
                for i in 0..<8 { _ = try await hit(CGPoint(x: 110, y: 124 + 29 * i)) }
                return input
            })
    }

    @Test("Web links do not authorize a native button from the same unplaced process")
    func unplacedButton() async throws {
        let native: Node = ["type": "Button", "role": "AXButton", "AXLabel": "Next", "pid": Int32(2),
                            "frame": ["x": 42, "y": 500, "width": 180, "height": 20], "AXFrame": "{{42,500},{180,20}}"]
        let result = try await unknownPage(extra: [native])
        let out = try #require((result.tree as? [Node])?.first?["children"] as? [Node])
        #expect(out.prefix(8).allSatisfy { $0["frame"] != nil })
        #expect(out.last?["frame"] == nil)
        #expect(out.last?["AXFrame"] == nil)
        #expect(result.uncorrectedWeb == [2])

        // Even if the native control was absent from the grid, it must
        // not acquire a frame through the visible list.
        let grid = try await unknownPage()
        let roots = try #require(grid.tree as? [Node])
        let frame = try #require(CollapsedChildrenRecovery.rect(of: native))
        let completed = try await WebControlRecovery.complete(
            roots, display: display, logger: SimUseLogger(),
            list: { .init(elements: [.init(pid: 2, frame: frame, isText: false)]) },
            unplaced: grid.unplaced, probe: { _ in native })
        #expect(completed.added == 0)
    }

    @Test("The visible list can be the first evidence of uncorrected web positions")
    func lateLink() async throws {
        let text: Node = ["role": "AXStaticText", "pid": 2, "traits": ["WebContent"],
                          "frame": ["x": 42, "y": 100, "width": 180, "height": 21]]
        let rows = try #require(page(height: 21.042).first?["children"] as? [Node])
        let frame = try #require(CollapsedChildrenRecovery.rect(of: rows[0]))
        let completed = try await WebControlRecovery.complete(
            [["pid": 1, "children": [text]]], display: display, logger: SimUseLogger(),
            list: { .init(elements: [.init(pid: 2, frame: frame, isText: false)]) }, probe: { _ in rows[0] })
        #expect(completed.added == 1)
        #expect(completed.uncorrectedWeb == [2])
        #expect(completed.advisory?.kind == .webPositionsUncorrected)
    }

    @Test("Rounding after a verified transform is not a new scale signal")
    func lateCorrectedLink() async throws {
        let rows = try #require(page(height: 21.021484375).first?["children"] as? [Node])
        let frame = try #require(CollapsedChildrenRecovery.rect(of: rows[1]))
        let transform = WebLinkPlacement.Transform(pid: 2, offset: 16)
        let completed = try await WebControlRecovery.complete(
            [["pid": 1, "children": [transform.apply(rows[0])]]], display: display, logger: SimUseLogger(),
            list: { .init(elements: [.init(pid: 2, frame: frame, isText: false)]) },
            unplaced: [2], transform: transform, probe: { _ in rows[1] })
        #expect(completed.added == 1)
        #expect(completed.uncorrectedWeb.isEmpty)
        #expect(completed.advisory == nil)
    }

    @Test("A link missing from the grid needs a hit in corrected coordinates")
    func missingLink() async throws {
        let tree = page()
        let rows = try #require(tree.first?["children"] as? [Node])
        let raw = try #require(CollapsedChildrenRecovery.rect(of: rows[10]))
        let (placed, out, _) = try await place(tree)
        let existing = out.filter { $0["AXLabel"] as? String != "Row 10" }
        let added = try await WebControlRecovery.missing(
            from: existing, elements: [.init(pid: 2, frame: raw, isText: false)], display: display, transform: placed.webTransform
        ) { point in rows[Int((point.y - 120) / 21)] }
        #expect(placed.advisory == nil)
        #expect(added.first?["AXLabel"] as? String == "Row 10")
        #expect(added.first.flatMap(CollapsedChildrenRecovery.rect) == CollapsedChildrenRecovery.rect(of: out[10]))
    }

    @Test("An unfamiliar scale is not a clean page, even if each top is integral")
    func unfamiliarScale() async throws {
        let (result, rows, probes) = try await place(page(height: 21.042, gap: 7.958))
        #expect(result.uncorrectedWeb == [2])
        #expect(result.advisory?.kind == .webPositionsUncorrected)
        #expect(rows.count == 29)
        #expect(probes == 0)
    }

    @Test("A single page with conflicting scales does not move an unrelated control")
    func mixedGeometry() async throws {
        var tree = page()
        var input = try #require(tree.first?["children"] as? [Node])
        let button = CGRect(x: 30, y: 754, width: 80, height: 28)
        input[28]["frame"] = ["x": button.minX, "y": button.minY, "width": button.width, "height": button.height]
        input[28]["AXFrame"] = NSStringFromRect(button)
        tree[0]["children"] = input
        let (result, rows, _) = try await place(tree)
        #expect(result.uncorrectedWeb == [2])
        #expect(CollapsedChildrenRecovery.rect(of: rows[28]) == button)
    }

    @Test("A web target identified by its value cannot be replaced at the same place")
    func valueChanged() async throws {
        var rows = try #require(page().first?["children"] as? [Node])
        rows[10]["AXLabel"] = nil
        rows[10]["AXValue"] = "Before"
        let target = try JSONDecoder().decode(AccessibilityElement.self, from: JSONSerialization.data(withJSONObject: rows[10]))
        rows[10]["AXValue"] = "After"
        let check = WebTargetCheck(pids: [2], display: display) { point in
            let i = Int((point.y - 120) / 21)
            return rows.indices.contains(i) ? rows[i] : nil
        }
        await #expect(throws: WebTargetCheck.Failure.self) { try await check.point(for: target) }
    }

    @Test("A raw read cannot probe or use an unverified centre")
    func raw() async throws {
        let result = try await RemoteFrameCorrector.recover(
            in: page() as NSArray, display: display, checkWeb: false,
            probe: { _ in Issue.record("Unexpected probe"); return nil }, recovery: { tree, _ in tree })
        #expect(result.uncorrectedWeb == [2])
        #expect(result.webTransform == nil)
    }

    @Test("The first hit can be just inside the next row, beyond the last midpoint")
    func nearBeginningOfNextRow() async throws {
        // At a depth of 11914 the first point can be less than one
        // sixteenth of a row past the start of the next hit interval.
        let (result, rows, count) = try await place(page(shift: 11.15))
        #expect(result.uncorrectedWeb.isEmpty)
        #expect(count == 7)
        let row = try #require(CollapsedChildrenRecovery.rect(of: rows[10]))
        #expect(abs(row.midY - 340.5) < 1.5)
    }

    @Test("An unscrolled desktop page uses the same zoom on both axes")
    func desktopLinks() async throws {
        let links: [Node] = [
            ["role": "AXLink", "pid": 2, "traits": ["WebContent"], "AXLabel": "First link",
             "frame": ["x": 3.288, "y": 113.1, "width": 34.524002, "height": 11.097]],
            ["role": "AXLink", "pid": 2, "traits": ["WebContent"], "AXLabel": "Third link",
             "frame": ["x": 3.288, "y": 131.2, "width": 38.223, "height": 11.097]],
            ["role": "AXLink", "pid": 2, "traits": ["WebContent"], "AXLabel": "Second link",
             "frame": ["x": 55.896004, "y": 113.1, "width": 45.209999, "height": 11.097]],
        ]
        let result = try await RemoteFrameCorrector.recover(
            in: links as NSArray, display: display, probe: { _ in Issue.record("Unexpected probe"); return nil },
            recovery: { tree, _ in tree })
        #expect(result.advisory == nil)
        #expect(result.uncorrectedWeb.isEmpty)
        #expect(WebLinkPlacement.risks(in: links).isEmpty)
        var changed = links[0]
        changed["frame"] = ["x": 3.288, "y": 113.1, "width": 34.524002, "height": 11.124]
        #expect(WebLinkPlacement.risks(in: [changed]) == [2])
    }

    @Test("Repeated links cannot establish horizontal zoom, even if their heights share a common divisor")
    func ambiguousZoom() async throws {
        let column: [Node] = (0..<8).map { i in
            ["role": "AXLink", "pid": 2, "traits": ["WebContent"], "AXLabel": "Link \(i)",
             "frame": ["x": 16.44, "y": 120 + 13 * Double(i), "width": 32.88, "height": 12.36]]
        }
        #expect(WebLinkPlacement.risks(in: column) == [2])
        let text: Node = ["role": "AXStaticText", "pid": 2, "traits": ["WebContent"],
                          "frame": ["x": 3.288, "y": 100, "width": 38.223, "height": 11.097]]
        #expect(WebLinkPlacement.risks(in: column + [text]) == [2])
    }

    @Test("Integer widths at half zoom need independent horizontal evidence from the same process")
    func halfZoom() async throws {
        let link: Node = ["role": "AXLink", "pid": 2, "traits": ["WebContent"],
                          "frame": ["x": 4, "y": 120, "width": 42, "height": 13.5]]
        var text: Node = ["role": "AXStaticText", "pid": 3, "traits": ["WebContent"],
                          "frame": ["x": 4, "y": 100, "width": 55.5, "height": 10.5]]
        #expect(WebLinkPlacement.risks(in: [link]) == [2])
        #expect(WebLinkPlacement.risks(in: [link, text]) == [2])
        text["pid"] = 2
        #expect(WebLinkPlacement.risks(in: [link, text]).isEmpty)
    }

    @Test("An isolated fractional link needs a full read even when the point matches")
    func desktopPoint() async throws {
        let json = #"[{"type":"Application","pid":999999,"frame":{"x":0,"y":0,"width":402,"height":874},"children":[{"type":"Link","role":"AXLink","AXLabel":"First link","pid":2,"traits":["WebContent"],"frame":{"x":3.288,"y":112.964,"width":34.524002,"height":11.097}}]}]"#
        let result = AccessibilityFetcher.FetchResult(data: Data(json.utf8), calibration: nil)
        let device = "00000000-0000-0000-0000-000000000000"
        let (outline, app, pid) = IOSSimDescribeUICommand.render(result, udid: device)
        let cached = OutlineCache.makePayload(outline: outline, udid: device, appPackage: app, processID: pid)
        let entry = try #require(cached.entries.first { $0.label == "First link" })
        var reads: [Bool] = []
        _ = try await IOSSimTapCommand.verifiedTarget(entry, cached: cached, touch: .center) { point in
            reads.append(point != nil)
            return result
        }
        #expect(reads == [true, false])

        // A point query also reads the frontmost tree. Extra elements
        // there can confirm the same zoom without another full read.
        let link: Node = ["role": "AXLink", "pid": 2, "traits": ["WebContent"],
                          "frame": ["x": 3.288, "y": 112.964, "width": 34.524002, "height": 11.097]]
        let text: Node = ["role": "AXStaticText", "pid": 2, "traits": ["WebContent"],
                          "frame": ["x": 3.288, "y": 150, "width": 38.223, "height": 11.097]]
        var confirmed = result
        confirmed.zoomedWeb = WebLinkPlacement.assess(in: [text, link]).zoomed
        reads.removeAll()
        _ = try await IOSSimTapCommand.verifiedTarget(entry, cached: cached, touch: .center) { point in
            reads.append(point != nil)
            return confirmed
        }
        #expect(reads == [true])
    }

    @Test("A zoomed file input without links does not imply vertical drift")
    func zoomedFileInput() async throws {
        let web: [Node] = [
            ["role": "AXHeading", "pid": Int32(2), "traits": ["WebContent"],
             "frame": ["x": 3.288, "y": 66.11, "width": 159.879, "height": 36.99]],
            ["role": "AXButton", "pid": Int32(2), "traits": ["WebContent"], "AXLabel": "e2e-file-input",
             "frame": ["x": 3.288, "y": 125.705, "width": 384.696, "height": 8.631]],
        ]
        let result = try await RemoteFrameCorrector.recover(
            in: web as NSArray, display: display,
            probe: { _ in Issue.record("Unexpected probe"); return nil }, recovery: { tree, _ in tree })
        #expect(result.uncorrectedWeb.isEmpty)
        #expect(result.advisory == nil)
        #expect(WebLinkPlacement.risks(in: web).isEmpty)
    }

    @Test("A zoomed target with a verified interior does not need responses in the surrounding whitespace")
    func zoomedInterval() async throws {
        let frame = CGRect(x: 3.288, y: 125.705, width: 384.696, height: 8.631)
        let node: Node = ["role": "AXButton", "type": "Button", "pid": Int32(2), "traits": ["WebContent"],
                          "AXLabel": "e2e-file-input", "frame": ["x": frame.minX, "y": frame.minY,
                                                              "width": frame.width, "height": frame.height]]
        let target = try JSONDecoder().decode(AccessibilityElement.self, from: JSONSerialization.data(withJSONObject: node))
        var probes: [CGPoint] = []
        let check = WebTargetCheck(pids: [2], display: display) { point in
            probes.append(point)
            return frame.contains(point) ? node : nil
        }
        let middle = try #require(try await check.point(for: target))
        #expect(middle == CGPoint(x: frame.midX, y: frame.midY))
        #expect(probes.contains { $0.y <= frame.midY - 2.5 })
        #expect(probes.contains { $0.y >= frame.midY + 2.5 })
    }
}
