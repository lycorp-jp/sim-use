// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import AppKit
import FBControlCore
import func FBSimulatorAX.AXExtractTraits
import Foundation

/// Reads elements into the dictionaries that `ui --json` shows as `raw`.
///
/// The values are those that the Mac elements of Apple's translation framework
/// give, but each element takes one request instead of one for each attribute.
/// The framework also keeps those Mac elements in one process-wide store, with
/// the roles of earlier reads; here nothing stays after a read.
struct AccessibilityTreeReader {
    typealias Values = [TranslatorClient.Attribute: Any]

    private static let baseAttributes: [TranslatorClient.Attribute] = [
        .frame, .role, .isRemoteElement, .label, .value, .identifier, .isEnabled, .traits,
    ]
    /// Only the raw tree of `ui --json` shows these.
    private static let rawAttributes: [TranslatorClient.Attribute] = [.help, .customActions, .roleDescription, .subrole]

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
        var attributes = Self.baseAttributes
        if children { attributes.append(.children) }
        if activationPoint { attributes.append(.activationPoint) }
        if includeRaw { attributes += Self.rawAttributes }
        let values = try read(attributes, element) ?? [:]
        var result = Self.dictionary(values, pid: element.pid, includeRaw: includeRaw)
        if activationPoint {
            let point = (values[.activationPoint] as? NSValue)?.pointValue ?? .zero
            result["activation_point"] = ["x": point.x, "y": point.y]
        }
        return (result, (values[.children] as? [Any] ?? []).compactMap { $0 as? AXPTranslationObject })
    }

    static func dictionary(_ values: Values, pid: pid_t, includeRaw: Bool) -> [String: Any] {
        let frame = frame(in: values)
        let isRemote = (values[.isRemoteElement] as? NSNumber)?.boolValue ?? false
        // The element that holds the content of another process is a group, whatever its role.
        let type = isRemote ? "Group" : (values[.role] as? NSNumber).flatMap { roles[$0.intValue] }
        let role = type.map { "AX\($0)" }
        let label = (values[.label] as? NSAttributedString)?.string ?? values[.label]
        var result: [String: Any] = [
            "AXFrame": NSStringFromRect(frame),
            "AXLabel": json(label),
            "AXUniqueId": json(values[.identifier]),
            "AXValue": json(values[.value]),
            "enabled": (values[.isEnabled] as? NSNumber)?.boolValue ?? false,
            "frame": ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height],
            "pid": pid,
            "role": json(role),
            "traits": json((values[.traits] as? NSNumber).map { AXExtractTraits($0.uint64Value) }),
            "type": json(type),
        ]
        guard includeRaw else { return result }
        let subrole = (values[.subrole] as? NSNumber).flatMap { subroles[$0.intValue] }.map { "AX\($0)" }
        result["content_required"] = false
        result["custom_actions"] = (values[.customActions] as? [NSDictionary] ?? []).compactMap { $0["AXPCustomActionName"] as? String }
        result["help"] = json(values[.help])
        result["role_description"] = json(roleDescription(values[.roleDescription], role: role, subrole: subrole))
        result["subrole"] = json(subrole)
        result["title"] = NSNull()
        return result
    }

    static func frame(in values: Values) -> CGRect {
        (values[.frame] as? NSValue)?.rectValue ?? .zero
    }

    /// The description that the app gives, or that of AppKit for the role.
    private static func roleDescription(_ given: Any?, role: String?, subrole: String?) -> Any? {
        if let given, given as? String != "" { return given }
        guard let role else { return nil }
        if role == "AXGenericElement" { return "" }
        return NSAccessibility.Role(rawValue: role).description(with: subrole.map(NSAccessibility.Subrole.init(rawValue:)))
    }

    private static func json(_ value: Any?) -> Any {
        guard let value else { return NSNull() }
        return JSONSerialization.isValidJSONObject([value]) ? value : String(describing: value)
    }

    /// The role numbers of the translation framework.
    private static let roles = [
        1: "Application", 2: "Button", 3: "CheckBox", 4: "GenericElement", 5: "Group", 6: "Heading", 7: "Image",
        8: "Link", 9: "RadioButton", 10: "ScrollArea", 11: "ScrollBar", 12: "TabGroup", 13: "Slider",
        14: "StaticText", 15: "TextField", 16: "WebArea", 17: "TextArea", 18: "Splitter", 19: "PopUpButton",
        20: "Sheet", 21: "Grid",
    ]

    private static let subroles = [
        1: "SearchField", 2: "TabButton", 3: "Switch", 4: "MapArea", 5: "SecureTextField", 6: "MapItem",
    ]

    private struct ElementID: Hashable {
        let pid: pid_t
        let object: UInt64

        init(_ element: AXPTranslationObject) {
            pid = element.pid
            object = element.objectID
        }
    }
}
