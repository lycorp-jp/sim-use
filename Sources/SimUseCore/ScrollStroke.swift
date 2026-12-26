// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

extension ScrollRegion {
    /// A stack of buttons and a scrolling list can have the same outline.
    /// A drag in the stack can still activate the button under the finger.
    func plannedStroke(
        in area: CGRect, direction: ScrollDirection, rows: [CGRect] = [],
        outline: Outline, correction: ScrollFailure? = nil
    ) throws -> (CGPoint, CGPoint) {
        let stroke = try Self.stroke(in: area, direction: direction, short: correction != nil, rows: rows)
        guard !controlRoles.isEmpty else { return stroke }
        let (start, end) = stroke
        let vertical = direction == .up || direction == .down
        let axis: KeyPath<CGPoint, CGFloat> = vertical ? \.y : \.x
        let sign: CGFloat = direction == .up || direction == .left ? 1 : -1
        // Distances measured from the start, increasing in the direction of travel.
        func position(_ point: CGPoint) -> CGFloat { sign * (point[keyPath: axis] - start[keyPath: axis]) }
        func point(_ distance: CGFloat) -> CGPoint {
            vertical ? CGPoint(x: start.x, y: start.y + sign * distance)
                     : CGPoint(x: start.x + sign * distance, y: start.y)
        }
        func span(_ frame: CGRect) -> ClosedRange<CGFloat> {
            let a = position(frame.origin)
            let b = position(CGPoint(x: frame.maxX, y: frame.maxY))
            return min(a, b)...max(a, b)
        }

        func interval(_ entry: Outline.Entry) -> ClosedRange<CGFloat>? {
            let frame = entry.frame.scrollRect
            guard !frame.isEmpty, vertical ? (frame.minX...frame.maxX).contains(start.x)
                : (frame.minY...frame.maxY).contains(start.y) else { return nil }
            return span(frame)
        }
        let controls = outline.entries.filter { controlRoles.contains($0.role) }.compactMap(interval)
        let length = position(end)
        // A SwiftUI link still fired on release 70 points beyond its edge.
        guard let edge = controls.filter({ $0.contains(0) }).map(\.upperBound).max(),
              length < edge + 80 else { return stroke }
        // A longer correction can scroll the covered match out of sight.
        if let correction { throw correction }
        let bounds = span(area)
        let limit = bounds.upperBound - 12
        if edge + 80 <= limit { return (start, point(edge + 80)) }

        // Keep the swipe on the same line through the pane. A gap alone
        // gives no evidence that the touch will reach the list.
        let alternative = outline.entries.compactMap { entry -> CGFloat? in
            guard entry.role == "StaticText" || entry.role == "Heading",
                  let range = interval(entry) else { return nil }
            let middle = (range.lowerBound + range.upperBound) / 2
            guard middle >= bounds.lowerBound + 8, middle <= limit - 24,
                  !controls.contains(where: { $0.overlaps((middle - 8)...(middle + 8)) }) else { return nil }
            return middle
        }.min { abs($0) < abs($1) }
        guard let alternative else {
            throw ScrollFailure("scroll_region: A swipe here could activate a control. No swipe sent for this step.",
                                "Run sim-use ui and choose a larger --in rectangle inside the list.")
        }
        return (point(alternative), point(min(alternative + max(24, length), limit)))
    }
}
