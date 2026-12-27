// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import Foundation
import IOSAccessibility

/// Reads an element and all elements below it, with many requests in flight.
struct FrameTreeReader {
    /// More requests at the same time do not make a read faster.
    static let window = 8

    let session: TranslatorSession
    let includeRaw: Bool

    func tree(from root: AXPTranslationObject) async throws -> [String: Any]? {
        let attributes = ElementValues.attributes(children: true, activationPoint: true, includeRaw: includeRaw)
        var nodes: [(element: AXPTranslationObject, parent: Int, result: [String: Any]?)] = [(root, -1, nil)]
        // An app can give an element that is its own child, or two times the same.
        var seen: Set<ElementID> = [ElementID(root)]
        var sent = 0, received = 0
        while received < nodes.count {
            while sent < nodes.count, sent - received < Self.window {
                try session.requestValues(attributes, of: nodes[sent].element)
                sent += 1
            }
            let values = try await session.nextValues()
            defer { received += 1 }
            // The element went away during the read.
            guard let values else { continue }
            nodes[received].result = ElementValues.dictionary(
                values, pid: nodes[received].element.pid, activationPoint: true, includeRaw: includeRaw)
            for case let child as AXPTranslationObject in values[.children] as? [Any] ?? [] where seen.insert(ElementID(child)).inserted {
                nodes.append((child, received, nil))
            }
        }
        // A child comes after its parent, so the last nodes are complete first.
        var children = [[[String: Any]]](repeating: [], count: nodes.count)
        for index in nodes.indices.reversed() {
            guard var result = nodes[index].result else { continue }
            result["children"] = Array(children[index].reversed())
            guard index > 0 else { return result }
            children[nodes[index].parent].append(result)
        }
        return nil
    }

    /// The values of one element, without its children.
    func element(_ element: AXPTranslationObject) async throws -> [String: Any]? {
        try session.requestValues(
            ElementValues.attributes(children: false, activationPoint: true, includeRaw: includeRaw), of: element)
        return try await session.nextValues().map {
            ElementValues.dictionary($0, pid: element.pid, activationPoint: true, includeRaw: includeRaw)
        }
    }

    private struct ElementID: Hashable {
        let pid: pid_t
        let object: UInt64

        init(_ element: AXPTranslationObject) { (pid, object) = (element.pid, element.objectID) }
    }
}
