// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Some iPad input views share a flat AX tree with their app, but use
/// portrait axes. The input assistant's Undo and Redo buttons are then
/// stacked on the same vertical line instead of sitting side by side.
struct LandscapeInputView {
    typealias Node = [String: Any]

    let display: CGRect
    let editor: CGRect

    init?(roots: [Node], display: CGRect?) {
        guard let display, display.width > display.height, roots.count == 1,
              let children = roots[0]["children"] as? [Node],
              let field = children.first(where: { ($0["traits"] as? [String])?.contains("IsEditing") == true }),
              let editor = OrientationCalibrator.frameRect(of: field), display.contains(editor)
        else { return nil }

        func assistant(_ id: String) -> CGRect? {
            children.first { $0["AXUniqueId"] as? String == id }.flatMap(OrientationCalibrator.frameRect)
        }
        guard let undo = assistant("assistantUndo"), let redo = assistant("assistantRedo"),
              abs(undo.midX - redo.midX) < 1, !undo.intersects(redo),
              children.contains(where: { node in
                  guard node["role"] as? String == "AXButton",
                        let frame = OrientationCalibrator.frameRect(of: node) else { return false }
                  return frame.minY >= display.height && frame.maxY <= display.width
              })
        else { return nil }

        self.display = display
        self.editor = editor
    }
}
