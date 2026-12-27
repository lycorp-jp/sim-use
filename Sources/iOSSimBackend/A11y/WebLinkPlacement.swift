// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// WebKit can enclose its 1000-point reference rectangle in 1001 points after
/// a scroll. The height identifies the scale, but not the scroll position.
/// See docs/ai/068 for the two observations needed to recover the origin.
@MainActor
enum WebLinkPlacement {
    typealias Node = [String: Any]
    typealias Probe = CollapsedChildrenRecovery.PointProbe

    static let warning = CommandAdvisory(
        kind: .webPositionsUncorrected,
        message: "Some web positions are uncorrected after scrolling. You can still use their numbers or labels. "
            + "Before tapping, sim-use checks the target and sends no tap if it cannot verify the position.")

    private static let scale: CGFloat = 1001.0 / 1000

    /// WebKit starts with integer content bounds. The difference of two
    /// single-precision edges lost up to 0.00147 pt at a depth of 16000.
    /// Keep the two models disjoint even for small elements.
    private static func enlarged(_ height: CGFloat) -> Bool {
        let units = height.rounded()
        return units > 0 && abs(height - units * scale) <= min(0.002, units * 0.00025)
    }

    struct Result {
        let roots: [Node]
        var pending: Set<Int> = []
        var scaled: Set<Int> = []
        var transform: Transform?
    }

    private struct Item {
        let pid: Int
        let frame: CGRect
        let label: String
        let role: String
        let id: String?

        @MainActor init?(_ node: Node) {
            guard WebControlRecovery.isWebContent(node), let pid = (node["pid"] as? NSNumber)?.intValue,
                  let frame = CollapsedChildrenRecovery.rect(of: node), !frame.isEmpty, !frame.isInfinite,
                  let role = node["role"] as? String else { return nil }
            self.pid = pid
            self.frame = frame
            self.role = role
            label = node["AXLabel"] as? String ?? ""
            id = node["AXUniqueId"] as? String
        }

        var needsCheck: Bool {
            WebLinkPlacement.needsCheck(isLink: role == "AXLink", width: frame.width, height: frame.height)
        }

        func same(as other: Item) -> Bool {
            pid == other.pid && role == other.role && id == other.id && label == other.label && frame == other.frame
        }

        func precedes(_ next: Item) -> Bool {
            pid == next.pid && role == "AXLink" && next.role == role && !next.label.isEmpty && next.label != label
                && abs(frame.maxY - next.frame.minY) <= 0.01
        }
    }

    private static func items(_ roots: [Node]) -> [Item] {
        var found: [Item] = []
        func visit(_ node: Node) {
            if let item = Item(node) { found.append(item) }
            (node["children"] as? [Node])?.forEach(visit)
        }
        roots.forEach(visit)
        return found
    }

    // The known ratio is a prerequisite for correction, not for the
    // warning. A different reference size can give a different ratio.
    // A page with no links can simply be zoomed. For example, the file
    // upload button in Safari has a fractional width and height before
    // any scroll. Without a link, require a vertical-only signal.
    nonisolated static func needsCheck(isLink: Bool, width: CGFloat, height: CGFloat) -> Bool {
        height != height.rounded() && (isLink || width == width.rounded())
    }

    // Infer a unit from horizontal measurements only. Including the height
    // in the divisor would let vertical drift select its own explanation.
    private static func uniformZoom(_ page: [Item]) -> Bool {
        func units(_ length: CGFloat) -> Int? {
            Int(exactly: (abs(length) * 1000).rounded())
        }
        func gcd(_ a: Int, _ b: Int) -> Int {
            b == 0 ? a : gcd(b, a % b)
        }
        var step = 0
        var widths: Set<Int> = []
        for item in page {
            guard let x = units(item.frame.minX), let w = units(item.frame.width), w > 0 else { return false }
            widths.insert(w)
            step = gcd(step, gcd(x, w))
        }
        // Repeated rows of one width are not independent evidence. A page
        // with only integer horizontal coordinates cannot establish zoom.
        guard widths.count > 1, step >= 100, step % 1000 != 0 else { return false }
        return page.allSatisfy { item in
            guard let h = units(item.frame.height) else { return false }
            return h > 0 && h.isMultiple(of: step)
        }
    }

    struct Assessment {
        var risks: Set<Int> = []
        var zoomed: Set<Int> = []
    }

    private static func assess(_ all: [Item]) -> Assessment {
        var result = Assessment()
        for (pid, page) in Dictionary(grouping: all, by: \.pid) where page.contains(where: \.needsCheck) {
            if uniformZoom(page) { result.zoomed.insert(pid) }
            else { result.risks.insert(pid) }
        }
        return result
    }

    static func assess(in roots: [Node]) -> Assessment { assess(items(roots)) }

    static func risks(in roots: [Node]) -> Set<Int> { assess(in: roots).risks }

    static func place(_ roots: [Node], display: CGRect, excluding excluded: Set<Int>, probe: Probe?) async throws -> Result {
        let all = items(roots)
        let affected = assess(all).risks
        var unchanged = Result(roots: roots, pending: affected)
        // Reconsider an old corner failure only if distinct rows agree.
        // A known scene offset takes precedence over the page model.
        for pid in affected.subtracting(excluded) {
            let rows = all.filter { $0.pid == pid && $0.role == "AXLink" && $0.needsCheck }
            if Set(rows.map { $0.frame.minY }).count >= 3 { unchanged.scaled.insert(pid) }
        }
        guard affected.count == 1, let pid = unchanged.scaled.first, let probe else { return unchanged }
        let page = all.filter { $0.pid == pid }
        let links = page.filter { $0.role == "AXLink" && !$0.label.isEmpty && display.contains($0.frame) }
            .sorted { $0.frame.minY < $1.frame.minY }
        // Do not infer a common origin across columns, overlapping lines or different zoom levels.
        guard links.count >= 3, page.allSatisfy({ enlarged($0.frame.height) }),
              zip(links, links.dropFirst()).allSatisfy({ $0.frame.maxY <= $1.frame.minY + 0.01 }),
              let offset = try await translation(links, display: display, probe: probe) else { return unchanged }

        let transform = Transform(pid: pid, offset: offset)
        return Result(roots: roots.map(transform.apply), scaled: [pid], transform: transform)
    }

    struct Transform {
        let pid: Int
        let offset: CGFloat

        @MainActor func corrected(_ original: CGRect) -> CGRect {
            var frame = original
            frame.origin.y = (frame.minY - offset) / scale
            frame.size.height = frame.height / scale
            return frame
        }

        @MainActor func apply(_ node: Node) -> Node {
            var node = node
            if let item = Item(node), item.pid == pid {
                let frame = corrected(item.frame)
                node["AXFrame"] = NSStringFromRect(frame)
                node["frame"] = ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
                // A control's activation point need not be its centre.
                if let point = node["activation_point"] as? [String: Any],
                   let y = (point["y"] as? NSNumber)?.doubleValue {
                    var adjusted = point
                    adjusted["y"] = (y - offset) / scale
                    node["activation_point"] = adjusted
                }
            }
            if let children = node["children"] as? [Node] { node["children"] = children.map(apply) }
            return node
        }
    }

    private static func translation(_ links: [Item], display: CGRect, probe: Probe) async throws -> CGFloat? {
        func hit(_ x: CGFloat, _ y: CGFloat) async throws -> Item? {
            try Task.checkCancellation()
            let point = CGPoint(x: x, y: y)
            guard display.contains(point) else { return nil }
            return (try? await probe(point)).flatMap(Item.init)
        }
        let first = links[links.count / 3].frame
        // A displaced centre can hit the next row. Use the row actually hit,
        // not the one we asked for, as the first reference.
        guard let anchor = try await hit(first.midX, first.midY), anchor.role == "AXLink",
              anchor.pid == links[0].pid, !anchor.label.isEmpty, enlarged(anchor.frame.height),
              anchor.frame.height >= 8, anchor.frame.height <= 32 else { return nil }
        var low = first.midY, high = low + anchor.frame.height
        var neighbour: Item?
        for step in 0..<4 {
            // A first hit just inside a row can leave all four midpoints
            // in that row. Spend the last probe on the untested end in
            // that case. The second edge must still confirm the estimate.
            let y = step == 3 && neighbour == nil ? high : (low + high) / 2
            guard let found = try await hit(first.midX, y) else { return nil }
            if anchor.same(as: found) {
                low = y
            } else if anchor.precedes(found), neighbour?.same(as: found) != false {
                high = y
                neighbour = found
            } else { return nil }
        }
        guard let neighbour else { return nil }
        let offset = anchor.frame.maxY - scale * (low + high) / 2
        let other = links[2 * links.count / 3]
        let edge = (other.frame.maxY - offset) / scale
        let inset = min(2, other.frame.height / 4)
        guard !other.same(as: anchor), !other.same(as: neighbour), inset > (high - low) / 2,
              let above = try await hit(other.frame.midX, edge - inset), other.same(as: above),
              let below = try await hit(other.frame.midX, edge + inset), other.precedes(below) else { return nil }
        return offset
    }
}
