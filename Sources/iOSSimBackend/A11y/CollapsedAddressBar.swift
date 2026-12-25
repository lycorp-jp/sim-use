// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// The address bar of Safari after a scroll, when only a small label remains at the bottom.
///
/// The page is visible around the label, and a hit-test there returns the elements of the page.
/// But a touch anywhere in that strip, over the full width of the screen, only opens the bar.
@MainActor
enum CollapsedAddressBar {
    /// The distance from the label up to the edge of the strip. The tree has nothing with that
    /// edge, so it was measured with taps on a page of links: 26 points on iPhone 17 Pro and
    /// iPhone SE (iOS 26.5) and iPhone 17 (iOS 27.2), and 17 on iPhone 16 Pro (iOS 18.5), always in portrait. The
    /// larger one hides a few elements on iOS 18 that a tap could reach. See docs/ai/045 to measure again.
    static let marginAboveLabel: CGFloat = 26

    /// `roots` without the elements of the page whose centre is in the strip, and their number.
    static func leaveOut(of roots: [[String: Any]], display: CGRect) -> (roots: [[String: Any]], count: Int) {
        guard let label = label(in: roots), label.midY > display.midY else { return (roots, 0) }
        let top = label.minY - marginAboveLabel
        var count = 0
        func without(_ nodes: [[String: Any]]) -> [[String: Any]] {
            nodes.compactMap { node in
                var node = node
                if let children = node["children"] as? [[String: Any]], !children.isEmpty {
                    node["children"] = without(children)
                } else if WebControlRecovery.isWebContent(node), let frame = CollapsedChildrenRecovery.rect(of: node), frame.midY >= top {
                    count += 1
                    return nil
                }
                return node
            }
        }
        return (without(roots), count)
    }

    static func advisory(count: Int) -> CommandAdvisory? {
        guard count > 0 else { return nil }
        let subject = count == 1 ? "1 element of the page is" : "\(count) elements of the page are"
        return CommandAdvisory(
            kind: .cutOffElements,
            message: "\(subject) under the collapsed address bar of Safari, where a tap only opens the bar, and not listed. Scroll the page a little to reach more."
        )
    }

    /// The open bar has the same identifier on a text field.
    private static func label(in nodes: [[String: Any]]) -> CGRect? {
        for node in nodes {
            if node["AXUniqueId"] as? String == "TabBarItemTitle", node["role"] as? String == "AXGenericElement",
               !WebControlRecovery.isWebContent(node) { return CollapsedChildrenRecovery.rect(of: node) }
            if let found = label(in: node["children"] as? [[String: Any]] ?? []) { return found }
        }
        return nil
    }
}
