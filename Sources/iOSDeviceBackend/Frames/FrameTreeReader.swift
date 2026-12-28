// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import DeviceInputProtocol
import Foundation
import IOSAccessibility
import SimUseCore

/// Reads an element and all elements below it, with many requests in flight.
struct FrameTreeReader {
    /// More requests at the same time do not make a read faster.
    static let window = 8
    /// How often an app without a frame is read, and the time between the reads.
    static let appReads = 8
    static let appPause = Duration.milliseconds(250)

    /// The app is on the screen, but gives no frame.
    struct AppNotReady: LocalizedError {
        var errorDescription: String? { "the app on the screen does not give its position yet" }
    }

    typealias Reading = (tree: [String: Any], webPage: DeviceReadReport.WebPage?, digest: Int)

    /// The attributes that show a movement. The others take the device much
    /// longer: of a page with 145 elements 4 seconds, and these 0.7.
    static let movement: [ElementAttribute] = [.children, .frame, .label, .value, .traits]

    struct ElementID: Hashable {
        let pid: pid_t
        let object: UInt64

        init(_ element: AXPTranslationObject) { (pid, object) = (element.pid, element.objectID) }
    }

    struct Node {
        let element: AXPTranslationObject
        let parent: Int
        var isWeb = false
        var frame = CGRect.zero
        var label: String?
        /// Of the values of `movement`.
        var digest = 0
        /// Nil for an element that is gone or not on the screen.
        var result: [String: Any]?
    }

    let session: TranslatorSession
    let includeRaw: Bool
    /// Nil when nobody needs the places of elements in a window that does not turn.
    var screen: DeviceState.Screen?

    /// Nil when `root` is gone. `point` is where the device found `root`, in the
    /// axes of the screen in portrait, and nil when `root` is the app.
    func tree(from root: AXPTranslationObject, foundAt point: CGPoint? = nil) async throws -> Reading? {
        let isApp = point == nil
        var (nodes, seen) = try await list(from: root, isApp: isApp)
        let digest = Self.digest(nodes)
        var webPage: DeviceReadReport.WebPage?
        var canAsk = true
        if isApp {
            let listed = nodes
            do {
                var correction = WebPageCorrection(session: session)
                var report = try await correction.correct(&nodes, seen: &seen)
                let missing = listed.count..<nodes.count
                try await read(&nodes, from: listed.count, seen: &seen)
                report.added = missing.count { nodes[$0].result != nil }
                if report.added < missing.count { report.isComplete = false }
                webPage = report == .init() ? nil : report
            } catch TranslatorSessionError.timeIsOver {
                throw TranslatorSessionError.timeIsOver
            } catch {
                // The list of the device is still better than no answer. The connection
                // can be gone or have answers left, so one more request could lose the list.
                (nodes, webPage, canAsk) = (listed, .init(isComplete: false), false)
            }
        }
        if canAsk { try await correctTurnedWindows(&nodes, foundAt: point) }
        // A child comes after its parent, so the last nodes are complete first.
        var children = [[[String: Any]]](repeating: [], count: nodes.count)
        for index in nodes.indices.reversed() {
            guard var result = nodes[index].result else { continue }
            result["children"] = Array(children[index].reversed())
            guard index > 0 else { return (result, webPage, digest) }
            children[nodes[index].parent].append(result)
        }
        return nil
    }

    /// What the screen shows now, for a comparison with the next read. Nil when
    /// `root` is gone.
    func movement(from root: AXPTranslationObject) async throws -> DeviceScreenReader.Movement? {
        let nodes = try await list(from: root, isApp: true, attributes: Self.movement).nodes
        guard nodes[0].result != nil else { return nil }
        return .init(digest: Self.digest(nodes), hasWebPage: nodes.contains(where: \.isWeb), appLabel: nodes[0].label ?? "", count: nodes.count)
    }

    private static func digest(_ nodes: [Node]) -> Int { nodes.map(\.digest).hashValue }

    private static func digest(_ values: ElementValues.Values) -> Int {
        var hasher = Hasher()
        hasher.combine(NSStringFromRect(ElementValues.frame(in: values)))
        hasher.combine(ElementValues.label(in: values))
        hasher.combine(values[.value].map(String.init(describing:)))
        hasher.combine((values[.traits] as? NSNumber)?.uint64Value)
        return hasher.finalize()
    }

    private func list(
        from root: AXPTranslationObject, isApp: Bool, attributes: [ElementAttribute]? = nil
    ) async throws -> (nodes: [Node], seen: Set<ElementID>) {
        var reads = 0
        while true {
            var nodes = [Node(element: root, parent: -1)]
            // An app can give an element that is its own child, or two times the same.
            var seen: Set<ElementID> = [ElementID(root)]
            try await read(&nodes, from: 0, seen: &seen, attributes: attributes)
            reads += 1
            // An app without a frame also lists no elements. That is not an empty screen.
            guard isApp, nodes[0].result != nil, nodes[0].frame.isEmpty else { return (nodes, seen) }
            guard reads < Self.appReads else { throw AppNotReady() }
            try await HostWait.poll(for: Self.appPause)
        }
    }

    private func read(
        _ nodes: inout [Node], from first: Int, seen: inout Set<ElementID>, attributes: [ElementAttribute]? = nil
    ) async throws {
        let attributes = attributes ?? ElementValues.attributes(children: true, activationPoint: true, includeRaw: includeRaw)
        var sent = first, received = first
        while received < nodes.count {
            while sent < nodes.count, sent - received < Self.window {
                try session.requestValues(attributes, of: nodes[sent].element)
                sent += 1
            }
            let values = try await session.nextValues()
            defer { received += 1 }
            // The element went away during the read.
            guard let values else { continue }
            nodes[received].isWeb = ElementValues.isWebContent(values)
            nodes[received].frame = ElementValues.frame(in: values)
            nodes[received].label = ElementValues.label(in: values)
            nodes[received].digest = Self.digest(values)
            nodes[received].result = ElementValues.dictionary(
                values, pid: nodes[received].element.pid, activationPoint: true, includeRaw: includeRaw)
            for case let child as AXPTranslationObject in values[.children] as? [Any] ?? [] where seen.insert(ElementID(child)).inserted {
                nodes.append(Node(element: child, parent: received))
            }
        }
    }

    private func correctTurnedWindows(_ nodes: inout [Node], foundAt point: CGPoint?) async throws {
        guard nodes[0].result != nil, let screen, let correction = TurnedWindowCorrection(session: session, screen: screen) else { return }
        if let point {
            // There is a point only on a screen with a certain orientation.
            try await correction.correct(&nodes, foundAt: point)
        } else if screen.isCertain(appSize: DeviceSize(width: nodes[0].frame.width, height: nodes[0].frame.height)) {
            try await correction.correct(&nodes)
        }
    }

    /// The values of one element, without its children. `point` is as for `tree`.
    func element(_ element: AXPTranslationObject, foundAt point: CGPoint? = nil) async throws -> [String: Any]? {
        try session.requestValues(
            ElementValues.attributes(children: false, activationPoint: true, includeRaw: includeRaw), of: element)
        guard let values = try await session.nextValues() else { return nil }
        var node = [Node(element: element, parent: -1, frame: ElementValues.frame(in: values))]
        node[0].result = ElementValues.dictionary(values, pid: element.pid, activationPoint: true, includeRaw: includeRaw)
        if let point { try await correctTurnedWindows(&node, foundAt: point) }
        return node[0].result
    }
}
