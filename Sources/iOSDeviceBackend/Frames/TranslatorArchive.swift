// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import Foundation

/// The requests to and the answers from the accessibility service, as archives.
enum TranslatorArchive {
    enum RequestType: UInt64 {
        case attribute = 2
        case frontmostApplication = 4
        case multipleAttributes = 5
        case hitTest = 6
    }

    /// The Mac needs a version of the framework that can name the request of an answer.
    static let isAvailable: Bool = {
        dlopen("/System/Library/PrivateFrameworks/AccessibilityPlatformTranslation.framework/AccessibilityPlatformTranslation", RTLD_NOW)
        guard let response = NSClassFromString("AXPTranslatorResponse"), NSClassFromString("AXPTranslatorRequest") != nil else { return false }
        return ["associatedRequestType", "treeDumpResponse"].allSatisfy { response.instancesRespond(to: NSSelectorFromString($0)) }
    }()

    /// An attribute with its number on the device, and not the number of `ElementAttribute`.
    static let guestAttributeType: UInt64 = 63

    static func request(
        _ type: RequestType, to element: AXPTranslationObject?, attributeType: UInt64 = 0, _ parameters: [String: Any]
    ) throws -> Data {
        guard let request = AXPTranslatorRequest.request(withTranslation: element ?? AXPTranslationObject()) as? AXPTranslatorRequest else {
            throw DTXError.undecodableValue
        }
        request.requestType = type.rawValue
        request.attributeType = attributeType
        request.parameters = parameters
        return try NSKeyedArchiver.archivedData(withRootObject: request, requiringSecureCoding: true)
    }

    /// The result of a request; nil for something that the device sent by
    /// itself, such as its own dump of the tree.
    static func answer(_ archive: Data) throws -> (type: RequestType, result: Any?)? {
        // The answer is an archive in an archive.
        let value = try decode(archive)
        guard let response = try (value as? Data).map(decode) ?? value, let response = response as? AXPTranslatorResponse,
              response.value(forKey: "treeDumpResponse") == nil,
              let type = (response.value(forKey: "associatedRequestType") as? NSNumber).flatMap({ RequestType(rawValue: $0.uint64Value) })
        else { return nil }
        return (type, response.resultData)
    }

    /// The decoder of the framework refuses some values that apps give, such as
    /// a URL, when it is strict. So this decoder is not strict, but it makes
    /// objects only of the classes below.
    private static func decode(_ archive: Data) throws -> Any? {
        let decoder = try NSKeyedUnarchiver(forReadingFrom: archive)
        decoder.requiresSecureCoding = false
        decoder.decodingFailurePolicy = .setErrorAndReturn
        defer { decoder.finishDecoding() }
        // Without this list the decoder has no limit, so there is no answer.
        guard let plist = try PropertyListSerialization.propertyList(from: archive, format: nil) as? [String: Any],
              let objects = plist["$objects"] as? [Any] else { throw DTXError.undecodableValue }
        for object in objects {
            guard let name = (object as? [String: Any])?["$classname"] as? String, !allowedClasses.contains(name) else { continue }
            decoder.setClass(UnknownObject.self, forClassName: name)
        }
        let value = decoder.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        if let error = decoder.error { throw error }
        return value
    }

    private static let allowedClasses: Set<String> = [
        "AXPTranslatorResponse", "AXPTranslationObject",
        "NSArray", "NSMutableArray", "NSDictionary", "NSMutableDictionary", "NSSet", "NSMutableSet", "NSOrderedSet",
        "NSString", "NSMutableString", "NSAttributedString", "NSMutableAttributedString",
        "NSNumber", "NSValue", "NSNull", "NSData", "NSMutableData", "NSDate", "NSURL",
    ]

    @objc(SimUseUnknownObject)
    private final class UnknownObject: NSObject, NSCoding {
        init?(coder: NSCoder) {}
        func encode(with coder: NSCoder) {}
    }
}
