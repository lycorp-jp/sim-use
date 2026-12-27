// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// The address bar of Safari, or the toolbar of an `SFSafariViewController`, after a scroll, when
/// only a small label remains.
///
/// The page is visible at the bottom, and a hit-test there returns the elements of the page.
/// But a touch anywhere in that strip, over the full width of the screen, only opens the bar.
@MainActor
enum CollapsedAddressBar {
    /// The distance from the label up to the edge of the strip. The tree has nothing with that
    /// edge, so it was measured with taps on a page of links: 26 points on iPhone 17 Pro and
    /// iPhone SE (iOS 26.5) and iPhone 17 (iOS 27.2), and 17 on iPhone 16 Pro (iOS 18.5), always in portrait. The
    /// larger one hides a few elements on iOS 18 that a tap could reach. See docs/ai/045 to measure again.
    static let marginAboveLabel: CGFloat = 26

    /// The height of the strip in an `SFSafariViewController`, whose label is at the top of the
    /// screen. It is 47 or 48 points on the iPhones that were measured. See docs/ai/045.
    static let safariViewStrip: CGFloat = 48

    /// On an iPad and in landscape the page gets the touches at the bottom too. The tree is the
    /// same there, so only the size of its root tells them apart: the open iPhone Duo is 669 points
    /// wide, and the narrowest iPad 744.
    private static let maxPhoneWidth: CGFloat = 700

    /// `roots` without the elements of the page whose centre is in the strip, and their number.
    static func leaveOut(of roots: [[String: Any]], display: CGRect) -> (roots: [[String: Any]], count: Int) {
        guard let top = topOfStrip(in: roots, display: display) else { return (roots, 0) }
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
            message: "\(subject) under the collapsed bar of Safari, where a tap only opens the bar, and not listed. Scroll the page a little to reach more."
        )
    }

    /// The only advisory that a read shows. Each read of an `SFSafariViewController` has the one
    /// about remote content, which would always hide the one about the bar.
    static func advisory(_ bar: CommandAdvisory?, remote: CommandAdvisory?, others: [CommandAdvisory?]) -> CommandAdvisory? {
        if let web = others.first(where: { $0?.kind == .webPositionsUncorrected }) { return web }
        if let remote {
            if let frames = others.first(where: { $0?.kind == .remoteFramesUnknown }) { return frames }
            return bar ?? remote
        }
        // The bar replaces only the last one, about cut-off elements.
        return others.dropLast().compactMap { $0 }.first ?? bar ?? others.last ?? nil
    }

    private static func topOfStrip(in roots: [[String: Any]], display: CGRect) -> CGFloat? {
        // The open bar of Safari has the same identifier on a text field.
        if let label = element("TabBarItemTitle", role: "AXGenericElement", in: roots).flatMap(CollapsedChildrenRecovery.rect) {
            return label.midY > display.midY ? label.minY - marginAboveLabel : nil
        }
        // The open toolbar of an `SFSafariViewController` has buttons, and the collapsed one has none.
        guard display.width < display.height, display.width < maxPhoneWidth,
              element("URL", role: "AXGenericElement", in: roots) != nil,
              element("ShareButton", in: roots) == nil, element("OpenInSafariButton", in: roots) == nil else { return nil }
        return display.maxY - safariViewStrip
    }

    /// The first element with the identifier that is not a part of a page.
    private static func element(_ identifier: String, role: String? = nil, in nodes: [[String: Any]]) -> [String: Any]? {
        for node in nodes {
            if node["AXUniqueId"] as? String == identifier, role == nil || node["role"] as? String == role,
               !WebControlRecovery.isWebContent(node) { return node }
            if let found = element(identifier, role: role, in: node["children"] as? [[String: Any]] ?? []) { return found }
        }
        return nil
    }
}
