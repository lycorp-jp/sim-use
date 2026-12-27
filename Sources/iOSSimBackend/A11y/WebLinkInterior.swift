// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A hint owned by a single screen read. Keep the reported bounds intact for
/// matching, and check the raw hit again before using the point for input.
/// See docs/ai/069-web-link-interior/000-plan.md.
struct WebLinkInterior {
    let pid: Int
    let frame: CGRect
    let rawFrame: CGRect
    let point: CGPoint

    /// Try moving away from the nearest edge first. A host view can take
    /// touches along any edge, and its width is not part of the AX frame.
    static func candidates(in frame: CGRect, display: CGRect) -> [CGPoint] {
        let x = frame.midX, y = frame.midY
        let dx = frame.width * 3 / 8, dy = frame.height * 3 / 8
        let moves: [(CGFloat, CGPoint)] = [
            (x - display.minX, CGPoint(x: x + dx, y: y)),
            (display.maxX - x, CGPoint(x: x - dx, y: y)),
            (y - display.minY, CGPoint(x: x, y: y + dy)),
            (display.maxY - y, CGPoint(x: x, y: y - dy)),
        ]
        return moves.sorted { $0.0 < $1.0 }.map(\.1).filter { display.contains($0) && frame.contains($0) }
    }

    @MainActor
    static func hit(_ point: CGPoint, using probe: CollapsedChildrenRecovery.PointProbe) async throws -> [String: Any]? {
        try Task.checkCancellation()
        do { return try await probe(point) }
        catch SimulatorReadError.noTranslationObject { return nil }
    }
}
