// SPDX-License-Identifier: Apache-2.0
import AppKit
import func FBSimulatorAX.AXExtractTraits
import Foundation

/// Turns the values that iOS gives for an element into the dictionary that
/// `ui --json` shows as `raw`. The same for a simulator and a physical device.
package enum ElementValues {
    package typealias Values = [ElementAttribute: Any]

    private static let baseAttributes: [ElementAttribute] = [
        .frame, .role, .isRemoteElement, .label, .value, .identifier, .isEnabled, .traits,
    ]
    /// Only the raw tree of `ui --json` shows these.
    private static let rawAttributes: [ElementAttribute] = [.help, .customActions, .roleDescription, .subrole]

    /// The attributes that `dictionary` needs.
    package static func attributes(children: Bool, activationPoint: Bool, includeRaw: Bool) -> [ElementAttribute] {
        baseAttributes + (children ? [.children] : []) + (activationPoint ? [.activationPoint] : []) + (includeRaw ? rawAttributes : [])
    }

    package static func dictionary(_ values: Values, pid: pid_t, activationPoint: Bool = false, includeRaw: Bool) -> [String: Any] {
        let frame = frame(in: values)
        let isRemote = (values[.isRemoteElement] as? NSNumber)?.boolValue ?? false
        // The element that holds the content of another process is a group, whatever its role.
        let type = isRemote ? "Group" : (values[.role] as? NSNumber).flatMap { roles[$0.intValue] }
        let role = type.map { "AX\($0)" }
        let label = label(in: values) ?? values[.label]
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
        if activationPoint {
            var point = (values[.activationPoint] as? NSValue)?.pointValue ?? .zero
            if !point.x.isFinite || !point.y.isFinite { point = .zero }
            result["activation_point"] = ["x": point.x, "y": point.y]
        }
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

    /// True for an element of a web page. `AXExtractTraits` calls this trait `WebContent`.
    package static func isWebContent(_ values: Values) -> Bool {
        (values[.traits] as? NSNumber).map { $0.uint64Value & (1 << 17) != 0 } ?? false
    }

    package static func label(in values: Values) -> String? {
        (values[.label] as? NSAttributedString)?.string ?? values[.label] as? String
    }

    /// Zero for an element without a place, such as `CGRect.null`. JSON has no infinite numbers.
    package static func frame(in values: Values) -> CGRect {
        guard let frame = (values[.frame] as? NSValue)?.rectValue,
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite) else { return .zero }
        return frame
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
}
