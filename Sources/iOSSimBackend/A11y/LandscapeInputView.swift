// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Some iPad input views share a flat AX tree with their app, but use
/// portrait axes. The input assistant's Undo and Redo buttons are then
/// stacked on the same vertical line instead of sitting side by side.
struct LandscapeInputView {
    typealias Node = [String: Any]

    let display: CGRect
    let editor: CGRect

    init?(roots: [Node], display: CGRect?) {
        guard let display, display.width > display.height, roots.count == 1,
              let children = roots[0]["children"] as? [Node],
              let field = children.first(where: { ($0["traits"] as? [String])?.contains("IsEditing") == true }),
              let editor = OrientationCalibrator.frameRect(of: field), display.contains(editor)
        else { return nil }

        func assistant(_ id: String) -> CGRect? {
            children.first { $0["AXUniqueId"] as? String == id }.flatMap(OrientationCalibrator.frameRect)
        }
        guard let undo = assistant("assistantUndo"), let redo = assistant("assistantRedo"),
              abs(undo.midX - redo.midX) < 1, !undo.intersects(redo)
        else { return nil }

        let frames = children.compactMap(Self.buttonFrame)
        let outside = Set(frames.filter { $0.minY >= display.height && $0.maxY <= display.width }
            .map(KeyRow.init))
        guard !outside.isEmpty else { return nil }
        rows = outside.intersection(frames.filter { $0.minY < display.height }.map(KeyRow.init))
        self.display = display
        self.editor = editor
    }

    // A normal app button can share a row's x interval. On portrait axes,
    // frame height gives the key width, with subpixel variation across keys.
    private struct KeyRow: Hashable {
        let span: Range<CGFloat>
        let keyWidth: CGFloat

        init(_ frame: CGRect) {
            span = frame.minX..<frame.maxX
            keyWidth = frame.height.rounded()
        }
    }

    private let rows: Set<KeyRow>
    private static let probeLimit = 12

    private static func buttonFrame(_ node: Node) -> CGRect? {
        guard node["role"] as? String == "AXButton",
              (node["children"] as? [Node])?.isEmpty != false else { return nil }
        return OrientationCalibrator.frameRect(of: node)
    }

    private func suspect(_ node: Node) -> CGRect? {
        guard let frame = Self.buttonFrame(node), rows.contains(KeyRow(frame)) else { return nil }
        return frame
    }

    private func position(_ frame: CGRect, using calibration: OrientationCalibration) -> CGRect? {
        guard calibration.advisory == nil, calibration.orientation.swapsDimensions,
              calibration.sceneOffset == .zero, calibration.sceneSize == nil,
              let canvas = calibration.native?.uiMetric(calibration.uiScale),
              CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height).contains(frame)
        else { return nil }
        let center = calibration.orientation.framebufferToUI(CGPoint(x: frame.midX, y: frame.midY), native: canvas)
        return CGRect(x: center.x - frame.height / 2, y: center.y - frame.width / 2,
                      width: frame.height, height: frame.width)
    }

    private func placed(_ node: Node, at frame: CGRect?, using calibration: OrientationCalibration) -> Node {
        var result = node
        result["activation_point"] = nil
        guard let frame else {
            result["frame"] = nil
            result["AXFrame"] = nil
            return result
        }
        result["frame"] = ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
        result["AXFrame"] = NSStringFromRect(frame)
        if let point = node["activation_point"] as? [String: NSNumber],
           let x = point["x"]?.doubleValue, let y = point["y"]?.doubleValue,
           x != 0 || y != 0, let canvas = calibration.native?.uiMetric(calibration.uiScale) {
            let mapped = calibration.orientation.framebufferToUI(CGPoint(x: x, y: y), native: canvas)
            if frame.contains(mapped) {
                result["activation_point"] = ["x": mapped.x, "y": mapped.y]
            }
        }
        return result
    }

    /// The hit itself verifies a point query. Never query the keyboard again for it.
    func placeHit(_ hit: Node, at point: CGPoint, using calibration: OrientationCalibration) -> Node {
        guard let raw = suspect(hit) else { return hit }
        let frame = position(raw, using: calibration)
        return placed(hit, at: frame?.contains(point) == true ? frame : nil, using: calibration)
    }

    @MainActor
    func place(_ root: Node, using calibration: OrientationCalibration,
               probe: OrientationCalibrator.HitTestProbe) async throws -> Node {
        guard var children = root["children"] as? [Node] else { return root }
        let counts = children.compactMap { $0["AXUniqueId"] as? String }
            .reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        var remaining = Self.probeLimit
        for index in children.indices {
            let node = children[index]
            guard let raw = suspect(node) else { continue }
            var verified: CGRect?
            if remaining > 0, let frame = position(raw, using: calibration),
               let id = node["AXUniqueId"] as? String, !id.isEmpty, counts[id] == 1,
               let pid = node["pid"] as? NSNumber, pid == root["pid"] as? NSNumber {
                try Task.checkCancellation()
                remaining -= 1
                if let hit = try? await probe(CGPoint(x: frame.midX, y: frame.midY)),
                   hit["pid"] as? NSNumber == pid, hit["AXUniqueId"] as? String == id,
                   Self.buttonFrame(hit) == raw {
                    verified = frame
                }
            }
            children[index] = placed(node, at: verified, using: calibration)
        }
        var result = root
        result["children"] = children
        return result
    }
}
