// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import FBControlCore
import Foundation
import IOSAccessibility

/// Reads elements into the dictionaries that `ui --json` shows as `raw`.
///
/// The values are those that the Mac elements of Apple's translation framework
/// give, but each element takes one request instead of one for each attribute.
/// The framework also keeps those Mac elements in one process-wide store, with
/// the roles of earlier reads; here nothing stays after a read.
struct AccessibilityTreeReader {
    typealias Values = ElementValues.Values

    let includeRaw: Bool
    let read: ([TranslatorClient.Attribute], AXPTranslationObject) throws -> Values?

    /// The element at a point. It needs no activation point.
    func element(_ element: AXPTranslationObject, nested: Bool) throws -> [String: Any] {
        nested ? try tree(from: element, activationPoints: false) : try dictionary(of: element, activationPoint: false).result
    }

    /// The element and all elements below it.
    ///
    /// The centre of a frame is not always where a touch activates the element:
    /// a row that hosts a switch answers only on the switch. So a tree has the
    /// activation points.
    func tree(from root: AXPTranslationObject) throws -> [String: Any] {
        try tree(from: root, activationPoints: true)
    }

    /// An app can give an element that is its own child or ancestor. While
    /// Control Center is open, the Dynamic Island element has itself as its only
    /// child. So a child that is on the path from the root is left out.
    private func tree(from element: AXPTranslationObject, activationPoints: Bool, path: Set<ElementID> = []) throws -> [String: Any] {
        var (result, children) = try dictionary(of: element, activationPoint: activationPoints, children: true)
        let path = path.union([ElementID(element)])
        result["children"] = try children
            .filter { !path.contains(ElementID($0)) }
            .map { try tree(from: $0, activationPoints: activationPoints, path: path) }
        return result
    }

    /// The elements of other processes at `points`, each one time.
    ///
    /// `pids` are the processes that the tree already has.
    func remoteElements(
        at points: [CGPoint], excluding pids: Set<pid_t>, hitTest: (CGPoint) throws -> AXPTranslationObject?
    ) throws -> [[String: Any]] {
        var frames: Set<String> = []
        return try points.compactMap { point in
            guard let hit = try hitTest(point), hit.pid > 0, !pids.contains(hit.pid) else { return nil }
            let found = try dictionary(of: hit, activationPoint: true).result
            return frames.insert(found["AXFrame"] as? String ?? "").inserted ? found : nil
        }
    }

    static func gridPoints(in region: CGRect, step: CGFloat = 50) -> [CGPoint] {
        stride(from: step, to: region.height - step, by: step).flatMap { y in
            stride(from: step, to: region.width - step, by: step).map { x in
                CGPoint(x: region.minX + x, y: region.minY + y)
            }
        }
    }

    static func pids(in tree: [String: Any]) -> Set<pid_t> {
        (tree["children"] as? [[String: Any]] ?? []).reduce(into: Set([tree["pid"] as? pid_t].compactMap { $0 })) { $0.formUnion(pids(in: $1)) }
    }

    private func dictionary(
        of element: AXPTranslationObject, activationPoint: Bool, children: Bool = false
    ) throws -> (result: [String: Any], children: [AXPTranslationObject]) {
        let attributes = ElementValues.attributes(children: children, activationPoint: activationPoint, includeRaw: includeRaw)
        let values = try read(attributes, element) ?? [:]
        let result = ElementValues.dictionary(values, pid: element.pid, activationPoint: activationPoint, includeRaw: includeRaw)
        return (result, (values[.children] as? [Any] ?? []).compactMap { $0 as? AXPTranslationObject })
    }

    private struct ElementID: Hashable {
        let pid: pid_t
        let object: UInt64

        init(_ element: AXPTranslationObject) {
            pid = element.pid
            object = element.objectID
        }
    }
}
