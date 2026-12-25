// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import CoreSimulator
import Foundation
import SimUseCore

/// Sends requests of our own to the accessibility service of a simulator.
///
/// It uses neither the process-wide `AXPTranslator` nor an idb type. The
/// caller must load the accessibility frameworks first, and must hold the
/// lock for reads: a request as a test client changes how the app answers
/// other reads.
final class TranslatorClient {
    /// The attribute numbers of `AXPTranslatorRequest`.
    enum Attribute: UInt64 {
        case activationPoint = 1
        case children = 8
        case customActions = 13
        case frame = 21
        case help = 23
        case identifier = 25
        case isEnabled = 27
        case label = 33
        case role = 45
        case roleDescription = 46
        case subrole = 51
        case value = 53
        case isRemoteElement = 66
        case traits = 77
    }

    private enum RequestType: UInt64 {
        case attribute = 2
        case frontmostApplication = 4
        case multipleAttributes = 5
        case hitTest = 6
    }

    private static let guestAttributeType: UInt64 = 63

    private let device: SimDevice
    private let clientType: UInt64
    private let timeout: TimeInterval
    private let queue = DispatchQueue(label: "sim-use.translator-client")
    private(set) var requestCount = 0

    /// `clientType` 4 is a test client.
    init(device: SimDevice, clientType: UInt64 = 0, timeout: TimeInterval = 5) {
        self.device = device
        self.clientType = clientType
        self.timeout = timeout
    }

    func frontmostApplication(display: UInt32) throws -> AXPTranslationObject? {
        try send(.frontmostApplication, to: AXPTranslationObject(), ["displayId": NSNumber(value: display)]) as? AXPTranslationObject
    }

    /// `point` is in the unrotated points of `display`.
    func hitTest(_ point: CGPoint, display: UInt32) throws -> AXPTranslationObject? {
        try send(.hitTest, to: AXPTranslationObject(), ["point": NSValue(point: point), "displayId": NSNumber(value: display)]) as? AXPTranslationObject
    }

    /// Reads all `attributes` in one request. An attribute without a value is
    /// absent. Nil when the service cannot read the element.
    func values(_ attributes: [Attribute], of element: AXPTranslationObject) throws -> [Attribute: Any]? {
        let result = try send(.multipleAttributes, to: element, ["attributes": attributes.map { NSNumber(value: $0.rawValue) }])
        guard let result = result as? [NSNumber: Any] else { return nil }
        return Dictionary(uniqueKeysWithValues: result.compactMap { number, value in Attribute(rawValue: number.uint64Value).map { ($0, value) } })
    }

    /// Reads an attribute by its number in the simulator, such as 3015.
    func guestAttribute(_ number: Int, of element: AXPTranslationObject) throws -> Any? {
        try send(.attribute, to: element, attributeType: Self.guestAttributeType, ["parameter": NSNumber(value: number)])
    }

    private func send(_ type: RequestType, to element: AXPTranslationObject, attributeType: UInt64 = 0, _ parameters: [String: Any]) throws -> Any? {
        guard let request = AXPTranslatorRequest.request(withTranslation: element) as? AXPTranslatorRequest else { return nil }
        request.requestType = type.rawValue
        request.attributeType = attributeType
        request.clientType = clientType
        request.parameters = parameters
        requestCount += 1
        let answered = DispatchSemaphore(value: 0)
        var response: AXPTranslatorResponse?
        device.sendAccessibilityRequestAsync(request, completionQueue: queue) {
            response = $0
            answered.signal()
        }
        guard answered.wait(timeout: .now() + timeout) == .success else {
            throw CLIError(errorDescription: "The accessibility service of the simulator did not answer in \(Int(timeout)) seconds.")
        }
        return response?.resultData
    }
}
