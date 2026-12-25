// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation

/// A system alert on a landscape screen whose elements have their frames on
/// the portrait axes (docs/ai/058).
///
/// The root has the landscape size, so without this the frames are converted a
/// second time for the touch, and the tap goes to another place.
struct PortraitAxesAlert {
    typealias Node = [String: Any]

    let calibration: OrientationCalibration
    private let canvas: NativePortraitSize
    private let elements: [(label: String?, frame: CGRect)]

    /// Nil on every other screen. Sends one hit-test, and only when the texts stand upright.
    static func find(
        in roots: [Node],
        native: NativePortraitSize?,
        probe: OrientationCalibrator.HitTestProbe,
        authoritative: AuthoritativeOrientation? = nil
    ) async -> PortraitAxesAlert? {
        guard let native, roots.count == 1, roots[0]["role"] as? String == "AXApplication",
              let display = OrientationCalibrator.frameRect(of: roots[0]), display.width > display.height
        else { return nil }
        let scale = OrientationCalibrator.uiPointScale(native: native, uiScreenSize: (width: Double(display.width), height: Double(display.height)))
        let canvas = native.uiMetric(scale)
        guard abs(display.width - canvas.height) <= 1, abs(display.height - canvas.width) <= 1 else { return nil }

        var texts: [CGRect] = [], buttons: [(node: Node, frame: CGRect)] = []
        var elements: [(label: String?, frame: CGRect)] = []
        var queue = children(of: roots[0])
        while let node = queue.popLast() {
            queue += children(of: node)
            guard let frame = OrientationCalibrator.frameRect(of: node) else { continue }
            elements.append((node["AXLabel"] as? String, frame))
            switch node["role"] as? String {
            case "AXStaticText": texts.append(frame)
            case "AXButton": buttons.append((node, frame))
            default: break
            }
        }
        let area = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height).insetBy(dx: -1, dy: -1)
        guard !texts.isEmpty, texts.allSatisfy({ $0.height > $0.width }),
              (texts + buttons.map(\.frame)).allSatisfy(area.contains),
              // Here only the keyboard is on the portrait axes.
              LandscapeInputEditor.frame(in: roots, display: display) == nil else { return nil }

        // A hit at the raw centre proves the portrait axes only when a landscape
        // frame at the same place would not get that touch too.
        let landscapes: [DisplayOrientation] = [.landscapeRight, .landscapeLeft]
        guard let target = buttons.first(where: { button in
            landscapes.allSatisfy {
                !button.frame.insetBy(dx: -1, dy: -1).contains($0.framebufferToUI(center(button.frame), native: canvas))
            }
        }), let hit = try? await probe(center(target.frame)),
            hit["AXLabel"] as? String == target.node["AXLabel"] as? String,
            let hitFrame = OrientationCalibrator.frameRect(of: hit),
            hitFrame.insetBy(dx: -1, dy: -1).contains(target.frame), target.frame.insetBy(dx: -1, dy: -1).contains(hitFrame)
        else { return nil }

        // The text of an alert is above its buttons. Buttons can be side by side,
        // so their own order says nothing.
        let upright = landscapes.filter { orientation in
            func y(_ frame: CGRect) -> CGFloat { orientation.framebufferToUI(center(frame), native: canvas).y }
            return texts.map(y).max()! < buttons.map { y($0.frame) }.min()!
        }
        var orientation = upright.count == 1 ? upright[0] : nil
        if orientation == nil, let reported = await authoritative?(), reported.swapsDimensions { orientation = reported }
        return PortraitAxesAlert(
            calibration: OrientationCalibration(
                orientation: orientation ?? .landscapeRight, native: native, uiScale: scale, probesUsed: 1,
                advisory: orientation == nil ? OrientationCalibrator.unconfirmed(.landscapeRight, probesUsed: 1) : nil
            ),
            canvas: canvas, elements: elements
        )
    }

    /// The tree with all elements at the place where the screen shows them.
    func placed(_ roots: [Node]) -> [Node] {
        roots.map { root in
            var root = root
            root["children"] = Self.children(of: root).map(placed)
            return root
        }
    }

    /// `point` is the native point of the hit-test. A hit from another app can
    /// have a correct frame. When the frame contains the visible point too, only
    /// an element of the alert is moved.
    func placedHit(_ hit: Node, at point: CGPoint) -> Node {
        guard let frame = OrientationCalibrator.frameRect(of: hit), frame.insetBy(dx: -1, dy: -1).contains(point),
              !frame.insetBy(dx: -1, dy: -1).contains(ui(point)) || isElement(hit, frame: frame) else { return hit }
        return placed(hit)
    }

    private func isElement(_ hit: Node, frame: CGRect) -> Bool {
        elements.contains {
            $0.label == hit["AXLabel"] as? String && $0.frame.insetBy(dx: -1, dy: -1).contains(frame)
                && frame.insetBy(dx: -1, dy: -1).contains($0.frame)
        }
    }

    private func placed(_ node: Node) -> Node {
        var result = node
        if let frame = OrientationCalibrator.frameRect(of: node) {
            let center = ui(Self.center(frame))
            let place = CGRect(x: center.x - frame.height / 2, y: center.y - frame.width / 2, width: frame.height, height: frame.width)
            result["frame"] = ["x": place.minX, "y": place.minY, "width": place.width, "height": place.height]
            result["AXFrame"] = NSStringFromRect(place)
            if let point = node["activation_point"] as? [String: NSNumber],
               let x = point["x"]?.doubleValue, let y = point["y"]?.doubleValue, frame.contains(CGPoint(x: x, y: y)) {
                let moved = ui(CGPoint(x: x, y: y))
                result["activation_point"] = ["x": moved.x, "y": moved.y]
            }
        }
        if node["children"] != nil { result["children"] = Self.children(of: node).map(placed) }
        return result
    }

    private func ui(_ point: CGPoint) -> CGPoint { calibration.orientation.framebufferToUI(point, native: canvas) }
    private static func center(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    private static func children(of node: Node) -> [Node] { node["children"] as? [Node] ?? [] }
}
