// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation

/// On a landscape iPad, a page that is being edited can have a keyboard with
/// its frames on the portrait axes, while the page itself has correct frames.
/// The sign is that Undo and Redo are stacked and not side by side.
enum LandscapeInputEditor {
    /// The frame of the edited field on such a page, else nil.
    static func frame(in roots: [[String: Any]], display: CGRect?) -> CGRect? {
        guard roots.count == 1, let display, display.width > display.height,
              let children = roots[0]["children"] as? [[String: Any]],
              let field = children.first(where: { ($0["traits"] as? [String])?.contains("IsEditing") == true }),
              let editor = OrientationCalibrator.frameRect(of: field), display.contains(editor)
        else { return nil }

        func assistant(_ id: String) -> CGRect? {
            children.first { $0["AXUniqueId"] as? String == id }.flatMap(OrientationCalibrator.frameRect)
        }
        guard let undo = assistant("assistantUndo"), let redo = assistant("assistantRedo"),
              abs(undo.midX - redo.midX) < 1, !undo.intersects(redo)
        else { return nil }
        return editor
    }
}
