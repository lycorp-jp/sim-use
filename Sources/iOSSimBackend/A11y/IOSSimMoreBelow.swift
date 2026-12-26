// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import SimUseCore

/// Tells that a list has content below the screen (docs/ai/065).
///
/// No hint is not proof of the end: without reliable evidence there is none.
enum IOSSimMoreBelow {
    /// An element without children, and the areas that contain it in the tree.
    private struct Leaf {
        let frame: CGRect
        let isImage: Bool
        let owners: [CGRect]
    }

    /// `hiddenBelow` is from `CutOffElements.find`.
    static func hint(
        roots: [AccessibilityElement], hiddenBelow: [CGRect], outline: Outline, appPackage: String
    ) -> String? {
        let screen = outline.screen.scrollRect
        // A widget of the home screen can reach below the screen, but nothing scrolls it.
        guard !screen.isEmpty, appPackage != BundleIdentifierResolver.springBoardBundleId else { return nil }
        let region = IOSSimScrollCommand.scrollRegion(in: roots)
        // When `scroll down` cannot choose an area, or takes another one, the hint would be wrong.
        guard region.keyboard == nil, !region.unlocatedKeyboard, let all = leaves(in: roots),
              let area = try? region.choose(in: outline, direction: .down, requested: nil).area,
              ScrollRegion.canScroll(area) else { return nil }

        // Without a container, panel or list, `scroll` swipes the page, and everything belongs to it.
        let isPage = region.containers.isEmpty && region.panels.isEmpty && area == screen
        let owned = all.filter { leaf in
            let part = leaf.frame.intersection(area)
            guard part.height > 0, leaf.frame.midX >= area.minX, leaf.frame.midX < area.maxX else { return false }
            guard region.panels.allSatisfy(leaf.owners.contains) else { return false }
            let containers = region.containers.filter { !$0.intersection(area).isEmpty }
            return containers.isEmpty || containers.contains(where: leaf.owners.contains)
        }
        // An image does not count: it can be a background that is larger than the screen.
        let isCut = owned.contains { !$0.isImage && $0.frame.minY < screen.maxY - 1 && $0.frame.maxY > screen.maxY + 1 }
        // A hidden element has no place in the tree. Outside of a page, a row in the same column shows its list.
        let isHidden = hiddenBelow.contains { hidden in
            isPage ? hidden.midX >= area.minX && hidden.midX < area.maxX : owned.contains {
                abs($0.frame.minX - hidden.minX) < 1 && abs($0.frame.width - hidden.width) < 1 && $0.frame.minY < hidden.minY
            }
        }
        return isCut || isHidden ? "More below: `sim-use scroll down`." : nil
    }

    /// Nil on a screen with an alert or a web page.
    private static func leaves(in roots: [AccessibilityElement]) -> [Leaf]? {
        var found: [Leaf] = [], stack = roots.map { ($0, [CGRect]()) }
        while let (node, owners) = stack.popLast() {
            if node.type == "Alert" || node.type == "WebArea" || node.traits?.contains("WebContent") == true { return nil }
            let frame = node.frame.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? .null
            if let children = node.children, !children.isEmpty {
                stack.append(contentsOf: children.map { ($0, owners + [frame]) })
            } else if !frame.isEmpty {
                found.append(Leaf(frame: frame, isImage: node.type == "Image", owners: owners))
            }
        }
        return found
    }
}
