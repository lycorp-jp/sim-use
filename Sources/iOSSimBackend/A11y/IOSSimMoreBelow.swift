// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import SimUseCore

/// Tells that a list has content below the screen (docs/ai/065).
///
/// No hint is not proof of the end: without reliable evidence there is none.
enum IOSSimMoreBelow {
    /// An element without children, and the containers and panels that it is in.
    private struct Leaf {
        let frame: CGRect
        let isImage: Bool
        let containers: [CGRect]
        let panels: [CGRect]
    }

    /// `hiddenBelow` is from `CutOffElements.find`.
    static func hint(
        roots: [AccessibilityElement], hiddenBelow: [CutOffElements.HiddenBelow], outline: Outline, appPackage: String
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
            guard region.panels.allSatisfy(leaf.panels.contains) else { return false }
            let containers = region.containers.filter { !$0.intersection(area).isEmpty }
            return containers.isEmpty || containers.contains(where: leaf.containers.contains)
        }
        // An image does not count: it can be a background that is larger than the screen.
        let isCut = owned.contains { !$0.isImage && $0.frame.minY < screen.maxY - 1 && $0.frame.maxY > screen.maxY + 1 }
        // A hidden element has no place in the tree. In a container or panel, the element before it must be there
        // too. For a list that only the outline knows, a row in the same column is enough.
        let isHidden = hiddenBelow.contains { hidden in
            let frame = hidden.frame
            guard frame.midX >= area.minX, frame.midX < area.maxX else { return false }
            if isPage { return true }
            guard region.containers.isEmpty, region.panels.isEmpty else {
                return hidden.previous.map { previous in owned.contains { isSame($0.frame, previous) } } ?? false
            }
            return owned.contains {
                abs($0.frame.minX - frame.minX) < 1 && abs($0.frame.width - frame.width) < 1 && $0.frame.minY < frame.minY
            }
        }
        return isCut || isHidden ? "More below: `sim-use scroll down`." : nil
    }

    private static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
    }

    /// Nil on a screen with an alert or a web page.
    private static func leaves(in roots: [AccessibilityElement]) -> [Leaf]? {
        var found: [Leaf] = [], stack = roots.map { ($0, [CGRect](), [CGRect]()) }
        while let (node, containers, panels) = stack.popLast() {
            if node.type == "Alert" || node.type == "WebArea" || node.traits?.contains("WebContent") == true { return nil }
            let frame = node.frame.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? .null
            if let children = node.children, !children.isEmpty {
                let kind = IOSSimScrollCommand.areaKind(node)
                let inner = (kind == .container ? containers + [frame] : containers, kind == .panel ? panels + [frame] : panels)
                stack.append(contentsOf: children.map { ($0, inner.0, inner.1) })
            } else if !frame.isEmpty {
                found.append(Leaf(frame: frame, isImage: node.type == "Image", containers: containers, panels: panels))
            }
        }
        return found
    }
}
