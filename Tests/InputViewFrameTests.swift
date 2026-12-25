// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import Testing

@MainActor
struct InputViewFrameTests {
    typealias Node = [String: Any]
    let display = CGRect(x: 0, y: 0, width: 1133, height: 744)

    func button(_ id: String, x: Double, y: Double) -> Node {
        ["role": "AXButton", "pid": pid_t(7), "AXUniqueId": id,
         "frame": ["x": x, "y": y, "width": 32, "height": 370],
         "activation_point": ["x": x + 16, "y": y + 185]]
    }

    func tree(keys: [Node], rotated: Bool = true) -> [Node] {
        let field: Node = ["traits": ["IsEditing"], "frame": ["x": 20, "y": 94, "width": 200, "height": 36]]
        let app = button("app", x: 20, y: 138)
        let undo = button("assistantUndo", x: 185, y: 20)
        let redo = button("assistantRedo", x: rotated ? 185 : 225, y: rotated ? 400 : 20)
        return [["role": "AXApplication", "pid": pid_t(7), "children": [field, app, undo, redo] + keys]]
    }

    @Test func leavesOtherTreesAlone() {
        let normal = tree(keys: [button("item", x: 24, y: 4)])
        #expect(LandscapeInputView(roots: normal, display: display) == nil)
        let outside = [button("item", x: 24, y: 759)]
        #expect(LandscapeInputView(roots: tree(keys: outside, rotated: false), display: display) == nil)
        #expect(LandscapeInputView(roots: tree(keys: outside), display: CGRect(x: 0, y: 0, width: 744, height: 1133)) == nil)
    }

    func calibration(_ side: DisplayOrientation) -> OrientationCalibration {
        OrientationCalibration(orientation: side, native: NativePortraitSize(width: 744, height: 1133),
                               probesUsed: 1, advisory: nil)
    }

    @Test(arguments: [DisplayOrientation.landscapeLeft, .landscapeRight])
    func rotatesOnlyVerifiedKeys(_ side: DisplayOrientation) async throws {
        let left = side == .landscapeLeft
        let x = left ? 608.0 : 104.0
        let keys = [button("middle", x: x, y: 382), button("edge", x: x, y: 759)]
        let roots = tree(keys: keys)
        let view = try #require(LandscapeInputView(roots: roots, display: display))
        var probes: [CGPoint] = []
        let root = try await view.place(roots[0], using: calibration(side)) { point in
            probes.append(point)
            return keys[probes.count - 1]
        }
        let children = try #require(root["children"] as? [Node])
        #expect(probes == [CGPoint(x: left ? 566 : 567, y: 624), CGPoint(x: left ? 189 : 944, y: 624)])
        #expect(OrientationCalibrator.frameRect(of: children[1]) == CGRect(x: 20, y: 138, width: 32, height: 370))
        let middle = children[4]
        #expect(OrientationCalibrator.frameRect(of: middle) == CGRect(x: left ? 381 : 382, y: 608, width: 370, height: 32))
        #expect((middle["activation_point"] as? [String: CGFloat])?["y"] == 624)
        #expect(middle["AXFrame"] as? String == NSStringFromRect(CGRect(x: left ? 381 : 382, y: 608, width: 370, height: 32)))
    }

    @Test(arguments: [DisplayOrientation.landscapeRight, .landscapeLeft])
    func appButtonInTheSameXRangeKeepsItsFrameAndCostsNoProbe(_ side: DisplayOrientation) async throws {
        let left = side == .landscapeLeft
        let x = left ? 688.0 : 24.0
        var info = button("info", x: x, y: 190)
        info["frame"] = ["x": x, "y": 190, "width": 32, "height": 32]
        let activation = ["x": x + 12, "y": 201.0]
        info["activation_point"] = activation

        var keys: [Node] = []
        for row in 0..<4 {
            let rowX = left ? 568 + row * 40 : 144 - row * 40
            for y in [4.0, 382.0, 759.0] {
                keys.append(button("digit-\(keys.count)", x: Double(rowX), y: y))
            }
        }
        let roots = tree(keys: [info] + keys)
        let view = try #require(LandscapeInputView(roots: roots, display: display))
        let mapping = calibration(side)
        var probes = 0
        let root = try await view.place(roots[0], using: mapping) { point in
            probes += 1
            let native = mapping.probeCGPoint(point)
            return keys.first { OrientationCalibrator.frameRect(of: $0)?.contains(native) == true }
        }
        let children = try #require(root["children"] as? [Node])
        let hit = view.placeHit(info, at: CGPoint(x: x + 16, y: 206), using: mapping)
        for node in [children[4], hit] {
            #expect(OrientationCalibrator.frameRect(of: node) == CGRect(x: x, y: 190, width: 32, height: 32))
            #expect(node["activation_point"] as? [String: Double] == activation)
        }
        #expect(probes == 12)
        #expect(children.dropFirst(5).count == 12)
        for key in children.dropFirst(5) {
            let frame = try #require(OrientationCalibrator.frameRect(of: key))
            #expect(frame.width == 370 && frame.height == 32 && display.contains(frame))
        }
    }

    @Test func pointQueryUsesTheHitOnlyWhereTheKeyWouldBe() throws {
        let key = button("digit", x: 104, y: 382)
        let roots = tree(keys: [key, button("edge", x: 104, y: 759)])
        let view = try #require(LandscapeInputView(roots: roots, display: display))
        let side = calibration(.landscapeRight)
        let hit = view.placeHit(key, at: CGPoint(x: 567, y: 624), using: side)
        #expect(OrientationCalibrator.frameRect(of: hit) == CGRect(x: 382, y: 608, width: 370, height: 32))
        let miss = view.placeHit(key, at: CGPoint(x: 120, y: 567), using: side)
        #expect(miss["frame"] == nil)
        #expect(miss["activation_point"] == nil)
    }

    @Test func rejectsHitsFromAnotherProcessAndDuplicateIDs() async throws {
        let keys = [button("a", x: 104, y: 4), button("a", x: 104, y: 382), button("b", x: 104, y: 759)]
        let roots = tree(keys: keys)
        let view = try #require(LandscapeInputView(roots: roots, display: display))
        var probes = 0
        let root = try await view.place(roots[0], using: calibration(.landscapeRight)) { _ in
            probes += 1
            var hit = keys[2]
            hit["pid"] = 8
            return hit
        }
        #expect(probes == 1)
        let children = try #require(root["children"] as? [Node])
        #expect(children.dropFirst(4).allSatisfy { $0["frame"] == nil })
    }

    @Test func withholdsUnconfirmedAndOverBudgetKeys() async throws {
        let keys = (0..<13).map { button("digit-\($0)", x: 104, y: Double($0 * 63)) }
        let roots = tree(keys: keys)
        let view = try #require(LandscapeInputView(roots: roots, display: display))
        var probes = 0
        let root = try await view.place(roots[0], using: calibration(.landscapeRight)) { _ in
            probes += 1
            return nil
        }
        #expect(probes == 12)
        let children = try #require(root["children"] as? [Node])
        for key in children.dropFirst(4) {
            #expect(key["frame"] == nil)
            #expect(key["activation_point"] == nil)
        }

        let data = try JSONSerialization.data(withJSONObject: [root])
        let decoded = try JSONDecoder().decode([AccessibilityElement].self, from: data)
        for id in ["digit-0", "digit-12"] {
            do {
                _ = try AccessibilityTargetResolver.resolveTarget(roots: decoded, query: .id(id), touch: .activation)
                Issue.record("An unverified key must not resolve to a tap")
            } catch ElementResolutionError.invalidFrame {
                // Both a miss and an exhausted budget leave the key without a target.
            }
        }
    }
}
