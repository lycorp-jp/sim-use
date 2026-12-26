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
///
/// On the open iPhone Duo in landscape, the whole tree of the system can be like
/// this: the home screen, Control Center and also an alert (docs/ai/061).
struct PortraitAxesAlert {
    typealias Node = [String: Any]

    let calibration: OrientationCalibration
    private let canvas: NativePortraitSize
    private let elements: [(label: String?, frame: CGRect)]
    /// Elements that only a hit-test finds are on the portrait axes too.
    private var isWholeTree = false

    /// The texts of an alert are as long as the alert is wide, about 260 pt.
    private static let minTextLength: CGFloat = 100

    /// Nil on every other screen. Only when the texts stand upright, sends one
    /// hit-test, or asks for the orientation if the root has the portrait size.
    ///
    /// `known` is the calibration of a display whose orientation CoreDevice gives,
    /// such as the open iPhone Duo. `native` is then the size of the closed one.
    static func find(
        in roots: [Node],
        native: NativePortraitSize?,
        known: OrientationCalibration? = nil,
        probe: OrientationCalibrator.HitTestProbe,
        authoritative: AuthoritativeOrientation? = nil
    ) async -> PortraitAxesAlert? {
        if let known { return await findOnOpenDuo(in: roots, closed: native, known: known, probe: probe) }
        guard let native, roots.count == 1, roots[0]["role"] as? String == "AXApplication",
              let display = OrientationCalibrator.frameRect(of: roots[0]) else { return nil }
        let scale = OrientationCalibrator.uiPointScale(native: native, uiScreenSize: (width: Double(display.width), height: Double(display.height)))
        let canvas = native.uiMetric(scale)
        let isPortrait = display.height > display.width
        let size = isPortrait ? display.size : CGSize(width: display.height, height: display.width)
        guard abs(size.width - canvas.width) <= 1, abs(size.height - canvas.height) <= 1 else { return nil }

        let (labels, buttons, elements) = contents(of: roots[0])
        let texts = labels.map(\.frame)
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
        let landscapes: [DisplayOrientation] = [.landscapeRight, .landscapeLeft]
        guard let target = buttons.first(where: { button in
            landscapes.allSatisfy { isDecisive(button.frame, orientation: $0, canvas: canvas) }
        }), let hit = try? await probe(center(target.frame)), isSame(hit, target.node, frame: target.frame) else { return nil }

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

    /// The tree of an app that has turned to landscape has a root with the size of
    /// the open screen. A root with the size of the closed one is on the portrait
    /// axes. An app that is only for portrait has a root of 469x669 and correct
    /// frames, so the size must be the same, not only similar.
    private static func findOnOpenDuo(
        in roots: [Node], closed: NativePortraitSize?, known: OrientationCalibration,
        probe: OrientationCalibrator.HitTestProbe
    ) async -> PortraitAxesAlert? {
        guard known.orientation.swapsDimensions, let closed, let canvas = known.native, closed != canvas,
              roots.count == 1, roots[0]["role"] as? String == "AXApplication",
              let display = OrientationCalibrator.frameRect(of: roots[0]),
              abs(display.width - closed.width) < 0.5, abs(display.height - closed.height) < 0.5 else { return nil }

        let (texts, buttons, elements) = contents(of: roots[0])
        // One character is not always wide enough to show the direction. A hit-test does not find
        // the status bar, which can be all that the tree has.
        let words = texts.filter { ($0.label?.count ?? 0) > 1 }
        let isUpright = !words.isEmpty && words.allSatisfy { $0.frame.height > $0.frame.width }
        if !isUpright {
            // The home screen has no texts. A hit-test finds nothing at a widget, and widgets are large.
            let area = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height).insetBy(dx: -1, dy: -1)
            let targets = buttons.filter { area.contains($0.frame) && isDecisive($0.frame, orientation: known.orientation, canvas: canvas) }
            guard let target = targets.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
                  let hit = try? await probe(center(target.frame)),
                  // The tree of Notification Center has only the icons behind it, and its clock gets the hit.
                  isSame(hit, target.node, frame: target.frame) || isUprightText(hit) else { return nil }
        }
        return PortraitAxesAlert(
            calibration: OrientationCalibration(
                orientation: known.orientation, native: canvas, probesUsed: isUpright ? 0 : 1, advisory: nil
            ),
            canvas: canvas, elements: elements, isWholeTree: true
        )
    }

    private static func contents(of root: Node) -> (
        texts: [(label: String?, frame: CGRect)], buttons: [(node: Node, frame: CGRect)], elements: [(label: String?, frame: CGRect)]
    ) {
        var texts: [(label: String?, frame: CGRect)] = [], buttons: [(node: Node, frame: CGRect)] = []
        var elements: [(label: String?, frame: CGRect)] = []
        var queue = children(of: root)
        while let node = queue.popLast() {
            queue += children(of: node)
            guard let frame = OrientationCalibrator.frameRect(of: node) else { continue }
            elements.append((node["AXLabel"] as? String, frame))
            switch node["role"] as? String {
            case "AXStaticText": texts.append((node["AXLabel"] as? String, frame))
            case "AXButton": buttons.append((node, frame))
            default: break
            }
        }
        return (texts, buttons, elements)
    }

    /// False when a landscape element with this frame would get a touch at the raw centre too.
    private static func isDecisive(_ frame: CGRect, orientation: DisplayOrientation, canvas: NativePortraitSize) -> Bool {
        !frame.insetBy(dx: -1, dy: -1).contains(orientation.framebufferToUI(center(frame), native: canvas))
    }

    private static func isSame(_ hit: Node, _ node: Node, frame: CGRect) -> Bool {
        guard hit["AXLabel"] as? String == node["AXLabel"] as? String,
              let hitFrame = OrientationCalibrator.frameRect(of: hit) else { return false }
        return hitFrame.insetBy(dx: -1, dy: -1).contains(frame) && frame.insetBy(dx: -1, dy: -1).contains(hitFrame)
    }

    private static func isUprightText(_ node: Node) -> Bool {
        guard node["role"] as? String == "AXStaticText", let label = node["AXLabel"] as? String, label.count > 1,
              let frame = OrientationCalibrator.frameRect(of: node) else { return false }
        return frame.height > frame.width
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
        guard let frame = OrientationCalibrator.frameRect(of: hit) else { return hit }
        let outer = frame.insetBy(dx: -1, dy: -1)
        if isWholeTree {
            // The clock of Notification Center gets hits far outside its frame, so the point
            // proves nothing for it.
            if isElement(hit, frame: frame) || Self.isUprightText(hit) { return placed(hit) }
            let isTurned = frame.maxX > canvas.width + 1 || outer.contains(ui(point)) && !outer.contains(point)
            return isTurned ? hit : placed(hit)
        }
        guard outer.contains(point), !outer.contains(ui(point)) || isElement(hit, frame: frame) else { return hit }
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

    /// Not limited to the screen: the home screen also has the widgets of the next page.
    private func ui(_ point: CGPoint) -> CGPoint { calibration.orientation.turned(point, native: canvas) }
    private static func center(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    private static func children(of node: Node) -> [Node] { node["children"] as? [Node] ?? [] }
}
