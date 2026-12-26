// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

package struct ScrollRegion {
    package var containers: [CGRect] = []
    package var panels: [CGRect] = []
    package var keyboard: CGRect?
    package var unlocatedKeyboard = false
    package var checkEdgeBands = false
    package var controlRoles: Set<String> = []
    /// Look for panes side by side, because the platform does not report where the page scrolls.
    package var checkColumns = false
    /// Areas of the keyboard that can be in front of two panes, such as its suggestions.
    package var suggestions: [CGRect] = []

    package init() {}

    private static let unclear = ScrollFailure("scroll_region: Cannot choose a safe scroll area.",
                                               "Run sim-use ui and specify --in x,y,width,height inside one list.")

    /// The screen without the keyboard.
    private func visible(in outline: Outline) throws -> CGRect {
        let screen = outline.screen.scrollRect
        guard !unlocatedKeyboard else {
            throw ScrollFailure("scroll_keyboard: The keyboard covers part of the screen.",
                                "Dismiss the keyboard before scrolling.")
        }
        var visible = screen
        if let keyboard, keyboard.intersects(screen) {
            visible.size.height = max(0, keyboard.minY - screen.minY)
        }
        return visible
    }

    /// The visible part of the panel in front, or of the screen. It can contain more than one list.
    func front(in outline: Outline) throws -> CGRect {
        let visible = try visible(in: outline)
        let panels = panels.map { $0.intersection(visible) }
        guard panels.allSatisfy({ $0 == panels.first }) else { throw Self.unclear }
        let front = panels.first ?? visible
        guard !front.isEmpty else { throw Self.unclear }
        return front
    }

    func resolve(in outline: Outline, requested: CGRect?) throws -> CGRect {
        if let requested {
            guard try visible(in: outline).contains(requested) else { throw Self.unclear }
            return requested
        }
        let front = try front(in: outline)
        if let area = try container(in: front) { return area }

        // UIKit can flatten a sheet to its visible controls. A list's
        // bbox includes offscreen rows, so derive the stroke from the
        // rows actually printed by ui, after its clipping checks.
        let lists = Self.lists(in: outline, front: front).values.map { $0.map(\.frame) }
        let bounds = lists.map { $0.reduce(CGRect.null) { $0.union($1) } }
        guard bounds.count > 1 else { return bounds.first ?? front }
        guard Self.areOneColumn(bounds), front.width < ScrollColumn.minPageWidth || Self.areMixed(lists) else { throw Self.unclear }
        return bounds.reduce(CGRect.null) { $0.union($1) }
    }

    /// Where a swipe can start when `resolve` joined more than one list. Empty in all other cases.
    func joinedRows(in outline: Outline) -> [CGRect] {
        let lists = listsForArea(in: outline)
        guard lists.count > 1 else { return [] }
        let rows = lists.values.flatMap { $0 }
        let content = rows.filter { !$0.isHeading }
        return (content.isEmpty ? rows : content).map(\.frame)
    }

    /// The visible rows of all lists. Empty when the area does not come from rows.
    func rows(in outline: Outline) -> [CGRect] { listsForArea(in: outline).values.flatMap { $0.map(\.frame) } }

    private func listsForArea(in outline: Outline) -> [Int: [(frame: CGRect, isHeading: Bool)]] {
        guard let front = try? front(in: outline), case .success(nil) = Result(catching: { try container(in: front) }) else { return [:] }
        return Self.lists(in: outline, front: front)
    }

    /// The one area that the platform says can scroll.
    private func container(in front: CGRect) throws -> CGRect? {
        let areas = containers.map { $0.intersection(front) }.filter { !$0.isEmpty }
        guard areas.allSatisfy({ $0 == areas.first }) else { throw Self.unclear }
        return areas.first
    }

    /// The visible rows of each list in the outline.
    private static func lists(in outline: Outline, front: CGRect) -> [Int: [(frame: CGRect, isHeading: Bool)]] {
        var lists: [Int: [(frame: CGRect, isHeading: Bool)]] = [:]
        for entry in outline.entries {
            guard let scope = entry.aliases.list?.scope else { continue }
            let row = entry.frame.scrollRect.intersection(front)
            if !row.isEmpty { lists[scope, default: []].append((row, entry.role == "Heading")) }
        }
        return lists
    }

    /// The outline makes a separate list of each kind of row, such as links, switches and headings,
    /// also when one view scrolls them all. That view has them in one column.
    private static func areOneColumn(_ lists: [CGRect]) -> Bool {
        lists.enumerated().allSatisfy { index, a in
            lists[(index + 1)...].allSatisfy { b in
                min(a.maxX, b.maxX) - max(a.minX, b.minX) >= min(a.width, b.width) / 2
            }
        }
    }

    /// Lists above each other can be two views, although a narrow page seldom has room for both.
    /// In one view, a row of one list is between two rows of another. The bounds do not show this:
    /// a row that the lower edge of a view cuts off still has its full frame, over the next view.
    static func areMixed(_ lists: [[CGRect]]) -> Bool {
        func isBetween(_ rows: [CGRect], _ others: [CGRect]) -> Bool {
            rows.contains { row in others.contains { $0.maxY <= row.minY } && others.contains { $0.minY >= row.maxY } }
        }
        // Compare whole lists, not the rows joined so far: the lists come in any order.
        var joined = [lists[0]], rest = Array(lists.dropFirst())
        while let next = rest.firstIndex(where: { list in joined.contains { isBetween(list, $0) || isBetween($0, list) } }) {
            joined.append(rest.remove(at: next))
        }
        return rest.isEmpty
    }

    /// The area for the first swipe. `isColumn` means that later screens must use the same area,
    /// because their content alone may no longer show the panes.
    package func choose(in outline: Outline, direction: ScrollDirection, requested: CGRect?) throws -> (area: CGRect, isColumn: Bool) {
        if requested == nil, checkColumns, direction == .up || direction == .down {
            let front = try front(in: outline)
            if !containers.contains(where: { $0.intersects(front) }) {
                let columns = ScrollColumn.find(in: outline, page: front, ignored: suggestions)
                let repeating = columns.filter(\.repeats)
                if repeating.count > 1 { throw Self.sideBySide(repeating) }
                if columns.count > 1, let column = repeating.first {
                    // One list in the column is already the best area. More than one is unclear.
                    let area = try resolve(in: outline, requested: nil)
                    if area != front { return (area, false) }
                    // A few buttons can be a fixed menu. Then a full pane beside them is the one that scrolls.
                    let possible = columns.filter { $0.repeats || $0.count > 3 }
                    if possible.count > 1 { throw Self.sideBySide(possible) }
                    return (column.area, true)
                }
            }
        }
        return (try resolve(in: outline, requested: requested), false)
    }

    private static func sideBySide(_ columns: [ScrollColumn]) -> ScrollFailure {
        let choices = columns.map { column in
            let area = column.area.integral.intersection(column.area)
            let values = [area.minX, area.minY, area.width, area.height].map { String(Int($0)) }.joined(separator: ",")
            return "--in \(values)" + (column.label.map { " (with \(String($0.prefix(40)).debugDescription))" } ?? "")
        }
        return ScrollFailure("scroll_region: The page has \(columns.count) parts side by side that can scroll.",
                             "Choose one part: \(choices.joined(separator: " or ")).")
    }

    /// The touch may differ from the frame centre, for example on a switch.
    static func point(_ entry: Outline.Entry) -> CGPoint {
        CGPoint(x: entry.touch?.x ?? entry.frame.x + entry.frame.width / 2,
                y: entry.touch?.y ?? entry.frame.y + entry.frame.height / 2)
    }

    /// Flat trees can expose an item under a fixed control even when a
    /// point query returns the item. Only check the edge of the viewport.
    func obstruction(
        of entry: Outline.Entry, in area: CGRect, outline: Outline, previous: Outline?
    ) -> ScrollFailure? {
        guard checkEdgeBands else { return nil }
        let point = Self.point(entry)
        let interior = area.insetBy(dx: min(48, area.width / 6), dy: min(48, area.height / 6))
        guard !interior.contains(point) else { return nil }
        let target = entry.frame.scrollRect
        for other in outline.entries where other.aliases.at != entry.aliases.at {
            let frame = other.frame.scrollRect
            guard !frame.isEmpty, !frame.contains(target), !target.contains(frame),
                  frame.maxX > area.minX, frame.minX < area.maxX,
                  frame.maxY > target.minY, frame.minY < target.maxY else { continue }
            if let scope = entry.aliases.list?.scope {
                guard other.aliases.list?.scope != scope else { continue }
            } else {
                // Without list membership, require evidence that the
                // neighbour stayed put while the content scrolled.
                guard previous?.entries.contains(where: {
                    $0.frame == other.frame && $0.role == other.role && $0.uniqueId == other.uniqueId && $0.label == other.label
                }) == true else { continue }
            }
            return ScrollFailure(
                "scroll_obscured: \(entry.label.debugDescription) at (\(Int(point.x)),\(Int(point.y))) may be covered by "
                    + "\(other.role) \(other.label.debugDescription).",
                "Use --in x,y,width,height to limit the search to the visible content.")
        }
        return nil
    }

    /// A smaller area has no room for a safe swipe.
    package static func canScroll(_ area: CGRect) -> Bool { min(area.width, area.height) >= 24 }

    /// With `rows`, the stroke moves to start on the nearest one.
    static func stroke(
        in area: CGRect, direction: ScrollDirection, short: Bool = false, rows: [CGRect] = []
    ) throws -> (CGPoint, CGPoint) {
        guard canScroll(area) else {
            throw ScrollFailure("scroll_region: The area is too small to swipe safely.", "Choose a larger --in rectangle.")
        }
        let factor = short ? 0.10 : 0.25
        let dx = direction == .right ? area.width * factor : direction == .left ? -area.width * factor : 0
        let dy = direction == .down ? area.height * factor : direction == .up ? -area.height * factor : 0
        let middle = CGPoint(x: area.midX + dx, y: area.midY + dy)
        let end = CGPoint(x: area.midX - dx, y: area.midY - dy)
        let starts = rows.map { nearest(to: middle, in: $0) }
        guard let start = starts.min(by: { distance($0, middle) < distance($1, middle) }) else { return (middle, end) }
        // The last points of a rectangle are not inside it, and can be outside the screen.
        return (start, nearest(to: CGPoint(x: start.x - 2 * dx, y: start.y - 2 * dy), in: area))
    }

    /// Not at the edge, where a touch can belong to a neighbour.
    private static func nearest(to point: CGPoint, in row: CGRect) -> CGPoint {
        let inner = row.insetBy(dx: min(8, row.width / 2), dy: min(8, row.height / 2))
        return CGPoint(x: min(max(point.x, inner.minX), inner.maxX), y: min(max(point.y, inner.minY), inner.maxY))
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}

extension Outline.Frame {
    package var scrollRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}
