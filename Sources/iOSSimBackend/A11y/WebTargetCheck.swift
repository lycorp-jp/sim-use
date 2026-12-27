// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

@MainActor
struct WebTargetCheck {
    let pids: Set<Int>
    let display: CGRect
    let probe: CollapsedChildrenRecovery.PointProbe

    struct Failure: LocalizedError, HintProviding {
        var errorDescription: String? { "Cannot verify this web target after scrolling. No tap was sent." }
        var hint: String? { "Run `sim-use screenshot --device <UDID> --json`. Use `tap --point` only if data.matchesUI is true and you can see the target." }
    }

    func point(for target: AccessibilityElement, query: AccessibilityQuery? = nil) async throws -> CGPoint? {
        guard let pid = target.pid, pids.contains(pid), target.traits?.contains("WebContent") == true else { return nil }
        guard let frame = target.frame, let role = target.type, !target.displayName.isEmpty || target.normalizedUniqueId != nil,
              frame.height >= 6, frame.width > 0 else { throw Failure() }
        let x = frame.x + frame.width / 2
        let y = frame.y + frame.height / 2
        func matches(_ y: CGFloat) async throws -> Bool {
            try Task.checkCancellation()
            let point = CGPoint(x: x, y: y)
            // No response is not a boundary. Require a real element on both sides.
            guard display.contains(point), let node = try? await probe(point) else { throw Failure() }
            guard (node["pid"] as? NSNumber)?.intValue == pid, WebControlRecovery.isWebContent(node),
                  node["role"] as? String == "AX" + role,
                  let rect = CollapsedChildrenRecovery.rect(of: node) else { return false }
            let label = (node["AXLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = (node["AXUniqueId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = node["AXValue"] as? String ?? (node["AXValue"] as? NSNumber)?.stringValue
            let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
            if case .value = query, value != target.normalizedValue { return false }
            let name = label?.isEmpty == false ? label : value
            return (name ?? "") == target.displayName && id == target.normalizedUniqueId
                && rect == CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
        }
        var inside: CGFloat?
        for step in [0.0, -0.65, 0.65, -1.3] {
            let candidate = y + step * frame.height
            if try await matches(candidate) { inside = candidate; break }
        }
        guard let inside else { throw Failure() }
        // A verified interior is sufficient. White space outside a zoomed
        // control can have no AX object, even on a page that never scrolled.
        if inside == y {
            let margin = max(2.5, min(frame.height / 5, 5))
            if try await matches(y - margin), try await matches(y + margin) {
                return CGPoint(x: x, y: y)
            }
        }
        func edge(_ direction: CGFloat) async throws -> CGFloat {
            var a = inside, b = a + direction * min(1.8 * frame.height, 96)
            guard try await !matches(b) else { throw Failure() }
            while abs(a - b) > 0.5 {
                let mid = (a + b) / 2
                if try await matches(mid) { a = mid } else { b = mid }
            }
            return a
        }
        let upper = try await edge(-1)
        let lower = try await edge(1)
        let middle = (upper + lower) / 2
        guard lower - upper >= 5, try await matches(middle) else { throw Failure() }
        return CGPoint(x: x, y: middle)
    }
}
