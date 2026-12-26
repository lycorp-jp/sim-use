// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation

/// A system alert on a landscape screen whose elements have their frames on
/// the portrait axes (docs/ai/058).
///
/// When the root has the landscape size, the frames would be converted a second
/// time for the touch, and the tap would go to another place. The root can also
/// have the portrait size (docs/ai/059); then the frames fit a portrait screen
/// that is not there.
struct PortraitAxesAlert {
    typealias Node = [String: Any]

    let calibration: OrientationCalibration
    private let canvas: NativePortraitSize
    private let elements: [(label: String?, frame: CGRect)]

    /// The texts of an alert are as long as the alert is wide, about 260 pt.
    private static let minTextLength: CGFloat = 100

    /// Nil on every other screen. Only when the texts stand upright, sends one
    /// hit-test, or asks for the orientation if the root has the portrait size.
    ///
    /// `known` is the calibration of a display whose orientation CoreDevice gives,
    /// such as the open iPhone Duo (docs/ai/060). Its panel then replaces `native`.
    static func find(
        in roots: [Node],
        native: NativePortraitSize?,
        known: OrientationCalibration? = nil,
        probe: OrientationCalibrator.HitTestProbe,
        authoritative: AuthoritativeOrientation? = nil
    ) async -> PortraitAxesAlert? {
        // On a portrait screen the frames of an alert are correct.
        guard known?.orientation.swapsDimensions != false, let native = known == nil ? native : known?.native,
              roots.count == 1, roots[0]["role"] as? String == "AXApplication",
              // The root of an alert on the open Duo has the size of the other screen.
              let display = known == nil ? OrientationCalibrator.frameRect(of: roots[0])
                  : CGRect(x: 0, y: 0, width: native.height, height: native.width)
        else { return nil }
        let scale = OrientationCalibrator.uiPointScale(native: native, uiScreenSize: (width: Double(display.width), height: Double(display.height)))
        let canvas = native.uiMetric(scale)
        let isPortrait = display.height > display.width
        let size = isPortrait ? display.size : CGSize(width: display.height, height: display.width)
        guard abs(size.width - canvas.width) <= 1, abs(size.height - canvas.height) <= 1 else { return nil }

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

        if isPortrait {
            // A hit-test proves nothing here: on a real portrait screen the frames
            // are correct too. A short text such as "0" is also taller than wide.
            guard !buttons.isEmpty, texts.contains(where: { $0.height >= minTextLength }),
                  let authoritative else { return nil }
            let reported = await authoritative()
            if let reported, !reported.swapsDimensions { return nil }
            // Without an answer the frames stay, and the warning says that they can be wrong.
            return PortraitAxesAlert(
                calibration: OrientationCalibration(
                    orientation: reported ?? .portrait, native: native, uiScale: scale, probesUsed: 0,
                    advisory: reported == nil ? OrientationCalibrator.unconfirmed(.portrait, probesUsed: 0) : nil
                ),
                canvas: canvas, elements: elements
            )
        }

        // A hit at the raw centre proves the portrait axes only when a landscape
        // frame at the same place would not get that touch too.
        let landscapes: [DisplayOrientation] = known.map { [$0.orientation] } ?? [.landscapeRight, .landscapeLeft]
        guard let target = buttons.first(where: { button in
            landscapes.allSatisfy {
                !button.frame.insetBy(dx: -1, dy: -1).contains($0.framebufferToUI(center(button.frame), native: canvas))
            }
        }), let hit = try? await probe(center(target.frame)),
            hit["AXLabel"] as? String == target.node["AXLabel"] as? String,
            let hitFrame = OrientationCalibrator.frameRect(of: hit),
            hitFrame.insetBy(dx: -1, dy: -1).contains(target.frame), target.frame.insetBy(dx: -1, dy: -1).contains(hitFrame)
        else { return nil }

        if let known {
            return PortraitAxesAlert(
                calibration: OrientationCalibration(orientation: known.orientation, native: native, uiScale: scale, probesUsed: 1, advisory: nil),
                canvas: canvas, elements: elements
            )
        }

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
            let size = calibration.orientation.uiSize(native: canvas)
            root["frame"] = ["x": 0.0, "y": 0.0, "width": size.width, "height": size.height]
            root["AXFrame"] = NSStringFromRect(CGRect(x: 0, y: 0, width: size.width, height: size.height))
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
        guard calibration.orientation.swapsDimensions else { return node }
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
