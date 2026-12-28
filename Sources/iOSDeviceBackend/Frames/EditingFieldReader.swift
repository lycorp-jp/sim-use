// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import Foundation
import IOSAccessibility

/// The text field that gets the keys of a keyboard.
public struct EditingField {
    /// The process of the app in front.
    public let app: Int
    /// In the format of the elements of a `DeviceScreenReader.Snapshot`, without children.
    public let element: Data
    /// The device keeps this number while the field exists.
    public let identity: UInt64
    /// The field has no text. Its value can still have a placeholder.
    public let isEmpty: Bool
}

/// Asks an app for its first responder. The list of all elements can miss it:
/// an app can hide the field in another element, and iOS leaves out what is
/// behind a popover.
/// Measurements: docs/ai/067-device-input-helper/006-editing-field.md
struct EditingFieldReader {
    /// The numbers of the attributes on the device.
    enum Attribute {
        static let firstResponder = 3002
        /// The elements that an element of an app hides from the list.
        static let hiddenElements = 2113
        /// Not known for a field of a web page.
        static let visibleTextRange = 2216
        /// Only for a field of a web page.
        static let showsPlaceholder = 2220
    }

    let reader: FrameTreeReader

    /// Nil when no text field gets the keys, or when it is not certain which one.
    func field(of app: AXPTranslationObject) async throws -> (element: AXPTranslationObject, values: [String: Any], isEmpty: Bool)? {
        guard let responder = try await reader.session.guestAttribute(Attribute.firstResponder, of: app) as? AXPTranslationObject else { return nil }
        var fields = try await editing([responder])
        if fields.isEmpty {
            let hidden = try await reader.session.guestAttribute(Attribute.hiddenElements, of: responder) as? [Any] ?? []
            fields = try await editing(hidden.compactMap { $0 as? AXPTranslationObject })
        }
        guard fields.count == 1, let field = fields.first else { return nil }
        return (field.element, field.values, try await isEmpty(field.element))
    }

    private func editing(_ elements: [AXPTranslationObject]) async throws -> [(element: AXPTranslationObject, values: [String: Any])] {
        var fields: [(AXPTranslationObject, [String: Any])] = []
        for element in elements {
            guard let values = try await reader.element(element), let traits = values["traits"] as? [String],
                  traits.contains("TextEntry"), traits.contains("IsEditing") else { continue }
            fields.append((element, values))
        }
        return fields
    }

    private func isEmpty(_ field: AXPTranslationObject) async throws -> Bool {
        if let range = try await reader.session.guestAttribute(Attribute.visibleTextRange, of: field) as? NSValue,
           range.rangeValue == NSRange(location: 0, length: 0) { return true }
        return (try await reader.session.guestAttribute(Attribute.showsPlaceholder, of: field) as? NSNumber)?.boolValue == true
    }
}
