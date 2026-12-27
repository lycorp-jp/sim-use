// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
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

    typealias Reading = (tree: [String: Any], webPage: DeviceReadReport.WebPage?)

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
        /// Nil for an element that is gone or not on the screen.
        var result: [String: Any]?
    }

    let session: TranslatorSession
    let includeRaw: Bool

    /// Nil when `root` is gone.
    func tree(from root: AXPTranslationObject, isApp: Bool) async throws -> Reading? {
        var (nodes, seen) = try await list(from: root)
        // An app without a frame also lists no elements. That is not an empty screen.
        var reads = 1
        while isApp, nodes[0].result != nil, nodes[0].frame.isEmpty {
            guard reads < Self.appReads else { throw AppNotReady() }
            try await HostWait.poll(for: Self.appPause)
            (nodes, seen) = try await list(from: root)
            reads += 1
        }
        var webPage: DeviceReadReport.WebPage?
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
            } catch {
                // The list of the device is still better than no answer.
                (nodes, webPage) = (listed, .init(isComplete: false))
            }
        }
        // A child comes after its parent, so the last nodes are complete first.
        var children = [[[String: Any]]](repeating: [], count: nodes.count)
        for index in nodes.indices.reversed() {
            guard var result = nodes[index].result else { continue }
            result["children"] = Array(children[index].reversed())
            guard index > 0 else { return (result, webPage) }
            children[nodes[index].parent].append(result)
        }
        return nil
    }

    private func list(from root: AXPTranslationObject) async throws -> (nodes: [Node], seen: Set<ElementID>) {
        var nodes = [Node(element: root, parent: -1)]
        // An app can give an element that is its own child, or two times the same.
        var seen: Set<ElementID> = [ElementID(root)]
        try await read(&nodes, from: 0, seen: &seen)
        return (nodes, seen)
    }

    private func read(_ nodes: inout [Node], from first: Int, seen: inout Set<ElementID>) async throws {
        let attributes = ElementValues.attributes(children: true, activationPoint: true, includeRaw: includeRaw)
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
            nodes[received].result = ElementValues.dictionary(
                values, pid: nodes[received].element.pid, activationPoint: true, includeRaw: includeRaw)
            for case let child as AXPTranslationObject in values[.children] as? [Any] ?? [] where seen.insert(ElementID(child)).inserted {
                nodes.append(Node(element: child, parent: received))
            }
        }
    }

    /// The values of one element, without its children.
    func element(_ element: AXPTranslationObject) async throws -> [String: Any]? {
        try session.requestValues(
            ElementValues.attributes(children: false, activationPoint: true, includeRaw: includeRaw), of: element)
        return try await session.nextValues().map {
            ElementValues.dictionary($0, pid: element.pid, activationPoint: true, includeRaw: includeRaw)
        }
    }
}
