// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import SimUseCore

/// Tells that a list has content below the screen (docs/ai/065).
///
/// No hint is not proof of the end: without reliable evidence there is none.
enum IOSSimMoreBelow {
    /// `hiddenBelow` is from `CutOffElements.find`.
    static func hint(
        roots: [AccessibilityElement], hiddenBelow: [CGRect], outline: Outline, appPackage: String
    ) -> String? {
        let screen = outline.screen.scrollRect
        // A widget of the home screen can reach below the screen, but nothing scrolls it.
        guard !screen.isEmpty, appPackage != BundleIdentifierResolver.springBoardBundleId else { return nil }
        let region = IOSSimScrollCommand.scrollRegion(in: roots)
        guard region.keyboard == nil, !region.unlocatedKeyboard,
              let cut = framesCutByEdge(in: roots, screen: screen) else { return nil }
        // When `scroll down` cannot choose an area, or takes another one, the hint would be wrong.
        guard let area = try? region.choose(in: outline, direction: .down, requested: nil).area,
              ScrollRegion.canScroll(area),
              (hiddenBelow + cut).contains(where: { $0.midX >= area.minX && $0.midX < area.maxX }) else { return nil }
        return "More below: `sim-use scroll down`."
    }

    /// The elements that the lower edge of the screen cuts. Nil on a screen with an alert or a web page.
    /// An image does not count: it can be a background that is larger than the screen.
    private static func framesCutByEdge(in roots: [AccessibilityElement], screen: CGRect) -> [CGRect]? {
        var found: [CGRect] = [], stack = roots
        while let node = stack.popLast() {
            if node.type == "Alert" || node.traits?.contains("WebContent") == true { return nil }
            if let children = node.children, !children.isEmpty {
                stack.append(contentsOf: children)
            } else if node.type != "Image", let frame = node.frame, frame.width > 0,
                      frame.y < Double(screen.maxY) - 1, frame.y + frame.height > Double(screen.maxY) + 1 {
                found.append(CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height))
            }
        }
        return found
    }
}
