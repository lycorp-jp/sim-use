// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The parts of a wide page that are side by side, such as a sidebar and its detail.
///
/// iOS does not say where a page scrolls. When it shows two panes, the centre of the screen, or
/// the one list that the outline found, can be in the pane that does not have the target.
struct ScrollColumn {
    /// From the top to the bottom of the page.
    let area: CGRect
    /// The column has a list, a grid or a stack of buttons, so it can be the one that scrolls.
    let repeats: Bool
    /// How many elements the column shows.
    let count: Int
    /// A name in the column, for a message.
    let label: String?

    /// Below this width a page shows one pane. All iPhones in portrait are narrower.
    static let minPageWidth: CGFloat = 600
    /// A narrower column that does not repeat is a part of the rows beside it, such as an image
    /// before them or a button after them.
    private static let minPaneWidth: CGFloat = 120

    /// The columns of `page` from left to right. `ignored` are areas of the keyboard.
    static func find(in outline: Outline, page: CGRect, ignored: [CGRect] = []) -> [ScrollColumn] {
        guard page.width >= minPageWidth else { return [] }
        let shown = outline.entries.filter { entry in
            let frame = entry.frame.scrollRect
            return !frame.isEmpty && frame.intersects(page)
                && !["Leading", "Trailing"].contains(entry.region.kind) && entry.role != "StatusBar"
                && !ignored.contains { $0.contains(CGPoint(x: frame.midX, y: frame.midY)) }
        }
        // A container can span two panes, and shows nothing itself.
        let items = shown.filter { entry in
            guard entry.role != "Group" else { return false }
            let frame = entry.frame.scrollRect
            return entry.role != "GenericElement"
                || !shown.contains { $0.aliases.at != entry.aliases.at && frame.contains($0.frame.scrollRect) }
        }

        let lists = Dictionary(grouping: items.filter { $0.aliases.list != nil }) { $0.aliases.list?.scope }
        let blocks = lists.values.map(union) + grids(of: items) + stacks(of: items)
        // A bar or a title above or below the content can span two panes.
        let content = blocks.reduce(CGRect.null) { $0.union($1) }
        var spans = blocks.map { Span($0, repeats: true) }
        spans += items.map(\.frame.scrollRect).filter { $0.maxY > content.minY && $0.minY < content.maxY }.map { Span($0, repeats: false) }

        var columns: [Span] = []
        for span in spans.sorted(by: { $0.minX < $1.minX }) {
            if let last = columns.last, span.minX < last.maxX {
                columns[columns.count - 1].maxX = max(last.maxX, span.maxX)
                columns[columns.count - 1].repeats = last.repeats || span.repeats
            } else {
                columns.append(span)
            }
        }
        return columns.filter { $0.repeats || $0.maxX - $0.minX >= minPaneWidth }.compactMap { column in
            let area = CGRect(x: column.minX, y: page.minY, width: column.maxX - column.minX, height: page.height).intersection(page)
            guard !area.isEmpty else { return nil }
            let inside = items.filter { area.intersects($0.frame.scrollRect) }
            let named = inside.filter { !$0.label.isEmpty }
            // Not a small icon, such as the button that clears a search field.
            let control = named.first { ["Button", "Cell", "Link"].contains($0.role) && $0.frame.width >= 60 }
            return ScrollColumn(area: area, repeats: column.repeats, count: inside.count,
                                label: (control ?? named.first)?.label)
        }
    }

    private struct Span {
        let minX: CGFloat
        var maxX: CGFloat
        var repeats: Bool

        init(_ frame: CGRect, repeats: Bool) {
            minX = frame.minX
            maxX = frame.maxX
            self.repeats = repeats
        }
    }

    /// Frames of one layout can differ by a point after they are rounded.
    private static let tolerance = 2

    private static func union(_ entries: [Outline.Entry]) -> CGRect {
        entries.reduce(.null) { $0.union($1.frame.scrollRect) }
    }

    /// Entries that `isAlike` puts together with the first one of a group.
    private static func groups(
        of entries: [Outline.Entry], isAlike: (Outline.Entry, Outline.Entry) -> Bool
    ) -> [[Outline.Entry]] {
        var groups: [[Outline.Entry]] = []
        for entry in entries {
            if let index = groups.firstIndex(where: { isAlike($0[0], entry) }) { groups[index].append(entry) } else { groups.append([entry]) }
        }
        return groups
    }

    private static func isNear(_ a: Int, _ b: Int) -> Bool { abs(a - b) <= tolerance }

    /// Cells of one size with two or more in a row, in two or more rows. `ListDetector` finds
    /// only lists with one cell in a row, and its numbers must not change.
    private static func grids(of entries: [Outline.Entry]) -> [CGRect] {
        groups(of: entries.filter { $0.frame.width >= 60 && $0.frame.height >= 30 }) {
            $0.role == $1.role && $0.aliases.list?.scope == $1.aliases.list?.scope && isNear($0.frame.width, $1.frame.width) && isNear($0.frame.height, $1.frame.height)
        }.flatMap(splitAtWideGap).compactMap { cells in
            let rows = groups(of: cells) { isNear($0.frame.y, $1.frame.y) }.filter { row in
                groups(of: row) { isNear($0.frame.x, $1.frame.x) }.count >= 2
            }
            return rows.count >= 2 ? union(rows.flatMap { $0 }) : nil
        }
    }

    /// Two panes can have cells of one size. The space between the panes is wider than the
    /// space between the cells of one grid.
    private static func splitAtWideGap(_ cells: [Outline.Entry]) -> [[Outline.Entry]] {
        let columns = groups(of: cells.sorted { $0.frame.x < $1.frame.x }) { isNear($0.frame.x, $1.frame.x) }
        let gaps = zip(columns, columns.dropFirst()).map { $1[0].frame.x - $0[0].frame.x - $0[0].frame.width }
        guard let smallest = gaps.min() else { return [cells] }
        var parts = [columns[0]]
        for (column, gap) in zip(columns.dropFirst(), gaps) {
            if gap > 2 * max(0, smallest) + 20 { parts.append(column) } else { parts[parts.count - 1] += column }
        }
        return parts
    }

    /// Three or more controls of one width under each other.
    private static func stacks(of entries: [Outline.Entry]) -> [CGRect] {
        let controls = entries.filter { ["Button", "Cell", "Link", "PopUpButton"].contains($0.role) && $0.frame.width >= 120 }
        return groups(of: controls) { isNear($0.frame.x, $1.frame.x) && isNear($0.frame.width, $1.frame.width) }.compactMap { stack in
            groups(of: stack) { isNear($0.frame.y, $1.frame.y) }.count >= 3 ? union(stack) : nil
        }
    }
}
