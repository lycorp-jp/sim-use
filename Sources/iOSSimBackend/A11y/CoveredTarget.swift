// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// The centre of a numbered target belongs to another control.
struct CoveredTargetError: LocalizedError, HintProviding {
    let target: OutlineCache.Payload.Entry
    let front: AccessibilityElement

    var errorDescription: String? {
        "\(target.role) \"\(target.label.prefix(48))\" is behind \(CoveredTarget.describe(front)), which gets a touch at (\(target.x),\(target.y)). Nothing was sent."
    }

    var hint: String? {
        "Scroll the target clear of that control, or close it, then run `sim-use ui` and tap again. To use the control in front, tap that one."
    }
}

/// Finds out who gets a touch at the centre of a target that did not move.
enum CoveredTarget {
    /// Throws when another control is in front of `target`. Returns an advisory when
    /// the touch goes to a control inside `target`.
    ///
    /// `hit` is the element that the system finds at the centre. `roots` is a complete
    /// read, which has the parents that `hit` does not know.
    static func check(
        _ target: OutlineCache.Payload.Entry, hit: AccessibilityElement?, in roots: [AccessibilityElement]
    ) throws -> CommandAdvisory? {
        guard let hit, hit.isActionable, hit.displayName != target.label, !isSame(hit, target) else { return nil }
        let paths = roots.flatMap { self.paths(from: $0) { isSame($0, hit) } }
        guard paths.count == 1, let path = paths.first,
              // The whole group that `hit` is in counts, because one tab can be
              // inside a large cell while its tab bar is not. A nil group: `hit`
              // contains the target.
              let group = path.first(where: { node in !node.flattened().contains { isSame($0, target) } }),
              roots.contains(where: { root in root.flattened().contains { isSame($0, target) } })
        else { return nil }
        let isInside = path.contains { isSame($0, target) } || frame(of: group).map { contains(target, $0) } == true
        guard isInside else { throw CoveredTargetError(target: target, front: hit) }
        return CommandAdvisory(
            kind: .innerControlTapped,
            message: "The centre of \(target.role) \"\(target.label.prefix(48))\" is on \(describe(hit)) inside it, so the tap went to that control.")
    }

    static func describe(_ element: AccessibilityElement) -> String {
        let place = frame(of: element).map { " (\($0.x),\($0.y) \($0.width)x\($0.height))" } ?? ""
        return "\(element.type ?? "Element") \"\(element.displayName.prefix(48))\"\(place)"
    }

    private static func paths(
        from node: AccessibilityElement, where matches: (AccessibilityElement) -> Bool
    ) -> [[AccessibilityElement]] {
        (matches(node) ? [[node]] : []) + (node.children ?? []).flatMap { paths(from: $0, where: matches).map { [node] + $0 } }
    }

    /// The whole points that the outline shows.
    private static func frame(of element: AccessibilityElement) -> Outline.Frame? {
        element.frame.map {
            Outline.Frame(
                x: Int($0.x.rounded()), y: Int($0.y.rounded()), width: Int($0.width.rounded()), height: Int($0.height.rounded()))
        }
    }

    private static func isSame(_ a: AccessibilityElement, _ b: AccessibilityElement) -> Bool {
        a.type == b.type && a.displayName == b.displayName && a.normalizedUniqueId == b.normalizedUniqueId
            && frame(of: a) == frame(of: b)
    }

    private static func isSame(_ element: AccessibilityElement, _ target: OutlineCache.Payload.Entry) -> Bool {
        guard let frame = frame(of: element) else { return false }
        return frame.width == target.w && frame.height == target.h
            && frame.x + frame.width / 2 == target.x && frame.y + frame.height / 2 == target.y
            && element.displayName == target.label
    }

    private static func contains(_ target: OutlineCache.Payload.Entry, _ frame: Outline.Frame) -> Bool {
        let x = target.x - target.w / 2, y = target.y - target.h / 2
        return frame.x >= x && frame.y >= y
            && frame.x + frame.width <= x + target.w && frame.y + frame.height <= y + target.h
    }
}
