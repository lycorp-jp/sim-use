// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

@MainActor
struct WebTargetCheck {
    let pids: Set<Int>
    let display: CGRect
    var interiors: [WebLinkInterior] = []
    let probe: CollapsedChildrenRecovery.PointProbe

    struct Failure: LocalizedError, HintProviding {
        var errorDescription: String? { "Cannot verify this web target after scrolling. No tap was sent." }
        var hint: String? { "Run `sim-use screenshot --device <UDID> --json`. Use `tap --point` only if data.matchesUI is true and you can see the target." }
    }

    func point(for target: AccessibilityElement, query: AccessibilityQuery? = nil) async throws -> CGPoint? {
        guard let pid = target.pid, target.traits?.contains("WebContent") == true else { return nil }
        let rect = target.frame.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        let saved = interiors.first { $0.pid == pid && $0.frame == rect && target.type == "Link" }
        guard saved != nil || pids.contains(pid) else { return nil }
        guard let frame = rect, let role = target.type, !target.displayName.isEmpty || target.normalizedUniqueId != nil,
              frame.height >= 6, frame.width > 0 else { throw Failure() }
        let x = frame.midX, y = frame.midY
        let margin = max(2.5, min(frame.height / 5, 5))
        func hit(_ point: CGPoint) async throws -> [String: Any]? {
            guard display.contains(point) else { throw Failure() }
            do { return try await WebLinkInterior.hit(point, using: probe) }
            catch is CancellationError { throw CancellationError() }
            catch { throw Failure() }
        }
        func sameTarget(_ node: [String: Any]) -> Bool {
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
                && rect == (saved?.rawFrame ?? frame)
        }
        func matches(_ y: CGFloat) async throws -> Bool {
            // No response is not a boundary. Require a real element on both sides.
            guard let node = try await hit(CGPoint(x: x, y: y)) else { throw Failure() }
            return sameTarget(node)
        }

        if let saved {
            return try await verifiedInterior([saved.point], in: frame, margin: margin, hit: hit, matches: sameTarget)
        }
        guard let centre = try await hit(CGPoint(x: x, y: y)) else {
            guard role == "Link" else { throw Failure() }
            return try await verifiedInterior(WebLinkInterior.candidates(in: frame, display: display),
                                              in: frame, margin: margin, hit: hit, matches: sameTarget)
        }
        var inside: CGFloat? = sameTarget(centre) ? y : nil
        for step in [-0.65, 0.65, -1.3] where inside == nil {
            let candidate = y + step * frame.height
            if try await matches(candidate) { inside = candidate; break }
        }
        guard let inside else { throw Failure() }
        // A verified interior is sufficient. White space outside a zoomed
        // control can have no AX object, even on a page that never scrolled.
        if inside == y {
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

    /// Prove three points in the same link. If a neighbour occupies one
    /// side, extend the interval on the other side and reuse both matching
    /// hits. Never use a gap as evidence for a boundary.
    private func verifiedInterior(
        _ candidates: [CGPoint], in frame: CGRect, margin: CGFloat,
        hit: (CGPoint) async throws -> [String: Any]?, matches: ([String: Any]) -> Bool
    ) async throws -> CGPoint {
        var remaining = 4
        for point in candidates {
            guard remaining >= 3 else { break }
            remaining -= 1
            guard let node = try await hit(point) else { continue }
            guard matches(node) else { throw Failure() }
            func confirms(_ delta: CGFloat) async throws -> Bool {
                let other = CGPoint(x: point.x, y: point.y + delta)
                guard frame.contains(other), display.contains(other), remaining > 0 else { return false }
                remaining -= 1
                guard let node = try await hit(other) else { return false }
                return matches(node)
            }
            let above = try await confirms(-margin)
            let below = try await confirms(margin)
            if above && below { return point }
            let step = above ? -margin : margin
            guard above || below, try await confirms(2 * step) else { throw Failure() }
            return CGPoint(x: point.x, y: point.y + step)
        }
        throw Failure()
    }
}
