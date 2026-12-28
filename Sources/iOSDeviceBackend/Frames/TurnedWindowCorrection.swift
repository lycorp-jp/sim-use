// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import DeviceInputProtocol
import Foundation
import IOSAccessibility

/// Corrects the places of the elements in a window that does not turn with the screen.
///
/// On an iPad, the window of the keyboard keeps the axes of the screen in
/// portrait. iOS gives the frames of its elements in these axes, and all other
/// frames in the axes of the interface. The window itself tells this: the corner
/// of the interface is at a corner of the window that is not its origin.
/// Work record: docs/ai/070-device-ui-with-frames/004-turned-windows.md
struct TurnedWindowCorrection {
    typealias Node = FrameTreeReader.Node
    typealias ElementID = FrameTreeReader.ElementID

    /// The numbers of the attributes on the device.
    enum Attribute {
        /// The windows of an app that can have elements.
        static let windows = 5001
        /// The corner of the interface in the axes of the window of an element.
        static let interfaceCorner = 5007
    }

    /// So many elements of a window are asked for at most before its frames are used.
    static let checks = 3

    private let session: TranslatorSession
    private let screen: DeviceState.Screen
    /// The corner of the interface in the axes of the screen in portrait.
    private let corner: CGPoint

    /// Nil when the axes of the interface are those of the screen in portrait.
    init?(session: TranslatorSession, screen: DeviceState.Screen) {
        guard screen.orientation != .portrait, let corner = screen.portraitPoint(DevicePoint(x: 0, y: 0)) else { return nil }
        (self.session, self.screen, self.corner) = (session, screen, CGPoint(x: corner.x, y: corner.y))
    }

    /// The first node is the app.
    func correct(_ nodes: inout [Node]) async throws {
        guard let windows = try await session.guestAttribute(Attribute.windows, of: nodes[0].element) as? [AXPTranslationObject] else { return }
        for window in windows where try await isTurned(window) {
            // The window of an app beside another one has a different size or corner.
            try session.requestValues([.frame], of: window)
            guard try await session.nextValues().map(ElementValues.frame) == portrait else { continue }
            let elements = try await session.guestAttribute(WebPageCorrection.Attribute.allElements, of: window) as? [AXPTranslationObject] ?? []
            let ids = Set(elements.map(ElementID.init))
            let members = nodes.indices.dropFirst().filter { nodes[$0].result != nil && ids.contains(ElementID(nodes[$0].element)) }
            guard try await isConfirmed(members.map { nodes[$0] }) else { continue }
            for index in members { place(&nodes[index]) }
        }
    }

    /// Corrects `nodes`, the element that the device found at `point` and those
    /// below it. `point` is in the axes of the screen in portrait.
    func correct(_ nodes: inout [Node], foundAt point: CGPoint) async throws {
        guard nodes[0].frame.contains(point), try await isTurned(nodes[0].element) else { return }
        for index in nodes.indices { place(&nodes[index]) }
    }

    private var portrait: CGRect {
        let isSideways = screen.orientation != .portraitUpsideDown
        return CGRect(x: 0, y: 0, width: isSideways ? screen.height : screen.width, height: isSideways ? screen.width : screen.height)
    }

    private func isTurned(_ element: AXPTranslationObject) async throws -> Bool {
        guard let found = (try await session.guestAttribute(Attribute.interfaceCorner, of: element) as? NSValue)?.pointValue else { return false }
        return abs(found.x - corner.x) < 1 && abs(found.y - corner.y) < 1
    }

    /// A hit test uses the axes of the screen in portrait. So it finds an element
    /// at the middle of the given frame only when the frame is also in these axes.
    private func isConfirmed(_ nodes: [Node]) async throws -> Bool {
        let places = nodes.filter { !$0.frame.isEmpty && portrait.contains($0.frame) }
        for check in 0..<min(Self.checks, places.count) {
            let node = places[check * places.count / Self.checks]
            let hit = try await session.hitTest(CGPoint(x: node.frame.midX, y: node.frame.midY))
            if hit.map(ElementID.init) == ElementID(node.element) { return true }
        }
        return false
    }

    private func place(_ node: inout Node) {
        guard var result = node.result, !node.frame.isEmpty else { return }
        node.frame = interfaceFrame(node.frame)
        result["AXFrame"] = NSStringFromRect(node.frame)
        result["frame"] = ["x": node.frame.minX, "y": node.frame.minY, "width": node.frame.width, "height": node.frame.height]
        if let point = result["activation_point"] as? [String: CGFloat], let x = point["x"], let y = point["y"], (x, y) != (0, 0) {
            let point = interfaceFrame(CGRect(x: x, y: y, width: 0, height: 0)).origin
            result["activation_point"] = ["x": point.x, "y": point.y]
        }
        node.result = result
    }

    /// The opposite of `DeviceState.Screen.portraitPoint`.
    private func interfaceFrame(_ frame: CGRect) -> CGRect {
        switch screen.orientation {
        case .landscapeRight: CGRect(x: frame.minY, y: screen.height - frame.maxX, width: frame.height, height: frame.width)
        case .landscapeLeft: CGRect(x: screen.width - frame.maxY, y: frame.minX, width: frame.height, height: frame.width)
        case .portraitUpsideDown: CGRect(x: screen.width - frame.maxX, y: screen.height - frame.maxY, width: frame.width, height: frame.height)
        case .portrait, nil: frame
        }
    }
}
