// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import SimUseCore

/// Tells that a list or page has content below the screen (docs/ai/055).
///
/// No hint is not proof of the end: without reliable evidence there is none.
enum AndroidMoreBelow {
    private static let webView = "android.webkit.WebView"

    /// The visible scroll containers, as `scroll` chooses from them.
    static func scrollContainers(in root: ElementNode) -> [CGRect] {
        var found: [CGRect] = [], stack = [root]
        while let node = stack.popLast() {
            if node.visibleToUser, node.scrollable { found.append(node.boundsInScreen.toFrame().scrollRect) }
            stack.append(contentsOf: node.children)
        }
        return found
    }

    /// `shown` are the windows that the outline prints. `root` has all of them.
    static func hint(root: ElementNode, shown: [ElementNode], screen: Outline.Frame) -> String? {
        let display = screen.scrollRect
        var best = CGRect.null, stack = shown
        while let node = stack.popLast() {
            let area = node.boundsInScreen.toFrame().scrollRect.intersection(display)
            if node.visibleToUser, node.scrollable, ScrollRegion.canScroll(area), hasMoreBelow(node),
               best.isNull || area.width * area.height > best.width * best.height {
                best = area
            }
            // The scroll actions inside a page are not reliable. An app can wrap the page in a second WebView.
            stack.append(contentsOf: node.className == webView
                ? node.children.filter { $0.className == webView } : node.children)
        }
        guard !best.isNull else { return nil }
        // With more than one area, `scroll` needs to be told which one.
        let areas = scrollContainers(in: root).map { $0.intersection(display) }.filter { !$0.isEmpty }
        let area = areas.allSatisfy { $0 == best } ? "" :
            " --in \(Int(best.minX)),\(Int(best.minY)),\(Int(best.width)),\(Int(best.height))"
        return "More below: `sim-use scroll down\(area)`."
    }

    private static func hasMoreBelow(_ node: ElementNode) -> Bool {
        switch node.className {
        case webView: return pageContinues(node)
        // A long text or a wheel scrolls its own value, not the screen.
        case "android.widget.EditText", "android.widget.NumberPicker": return false
        default: break
        }
        if node.scrollActions.contains("down") { return true }
        guard node.scrollActions.contains("forward"),
              Set(node.scrollActions).isDisjoint(with: ["up", "left", "right"]) else { return false }
        return runsDown(node)
    }

    /// Chrome keeps the `down` action at the end of a page. It reports text below the
    /// screen as invisible, with no height, at the lower edge of the page.
    private static func pageContinues(_ page: ElementNode) -> Bool {
        let edge = page.boundsInScreen.bottom
        var stack = page.children
        while let node = stack.popLast() {
            let bounds = node.boundsInScreen
            if !node.visibleToUser, bounds.top == edge, bounds.bottom == edge, bounds.width > 0,
               !(node.text.isEmpty && node.contentDescription.isEmpty) {
                return true
            }
            stack.append(contentsOf: node.children)
        }
        return false
    }

    /// `forward` is also the next page of a pager, so the children must be in one column.
    private static func runsDown(_ node: ElementNode) -> Bool {
        switch node.className {
        case "android.widget.ScrollView", "android.widget.ListView": return true
        case "android.widget.HorizontalScrollView": return false
        default: break
        }
        let rows = node.children.map(\.boundsInScreen).filter { $0.width > 0 && $0.height > 0 }.sorted { $0.top < $1.top }
        return rows.count > 1 && zip(rows, rows.dropFirst()).allSatisfy { $0.bottom <= $1.top }
    }
}
