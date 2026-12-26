// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

@MainActor
struct InputViewCalibrationTests {
    private let native = NativePortraitSize(width: 744, height: 1133)

    @Test(arguments: [DisplayOrientation.landscapeLeft, .landscapeRight])
    func usesTheEditorWhenKeysReportPortraitFrames(_ side: DisplayOrientation) async {
        let left = side == .landscapeLeft
        let editor = CGRect(x: 20, y: 94, width: 200, height: 36)
        let back = CGRect(x: 10, y: 32, width: 44, height: 44)
        let buttons = [
            node("assistantUndo", CGRect(x: left ? 520 : 204, y: left ? 1078 : 15, width: 20, height: 40)),
            node("assistantRedo", CGRect(x: left ? 520 : 204, y: left ? 1033 : 60, width: 20, height: 40)),
        ] + (0..<4).map { index in
            node("digit-\(index)", CGRect(x: (left ? 568 : 24) + 40 * index, y: 759, width: 32, height: 370))
        }
        let root = node("app", CGRect(x: 0, y: 0, width: 1133, height: 744), role: "AXApplication")
        var field = node("editor", editor, role: "AXTextField")
        field["traits"] = ["TextEntry", "IsEditing"]
        var tree = root
        tree["children"] = [field, node("back", back)] + buttons
        let result = await AccessibilityFetcher.calibrate(
            info: [tree] as NSArray, native: native,
            probe: { point in
                let ui = side.framebufferToUI(point, native: self.native)
                if editor.contains(ui) { return field }
                if back.contains(ui) { return self.node("back", back) }
                return nil
            }, logger: SimUseLogger(writeToStdErr: false))
        #expect(result.orientation == side)
        #expect(result.advisory == nil)
        #expect(result.probesUsed <= OrientationCalibrator.defaultMaxProbes)
    }

    @Test func leavesNormalAndScrolledLayoutsAlone() {
        let display = CGRect(x: 0, y: 0, width: 1133, height: 744)
        var field = node("editor", CGRect(x: 20, y: 94, width: 200, height: 36), role: "AXTextField")
        field["traits"] = ["IsEditing"]
        let children = [
            field,
            node("assistantUndo", CGRect(x: 28, y: 510, width: 22, height: 49)),
            node("assistantRedo", CGRect(x: 74, y: 510, width: 22, height: 49)),
            node("key", CGRect(x: 382, y: 608, width: 370, height: 32)),
        ]
        let hidden = node("row", CGRect(x: 20, y: 800, width: 200, height: 44))
        for nodes in [children, children + [hidden], [field, hidden]] {
            #expect(LandscapeInputView(roots: [["children": nodes]], display: display) == nil)
        }
    }

    private func node(_ id: String, _ rect: CGRect, role: String = "AXButton") -> [String: Any] {
        ["role": role, "AXUniqueId": id,
         "frame": ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height]]
    }
}
