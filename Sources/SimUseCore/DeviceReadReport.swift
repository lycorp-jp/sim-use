// SPDX-License-Identifier: Apache-2.0

/// How `ui` read the screen of a physical device.
public struct DeviceReadReport: Codable, Equatable, Sendable {
    public enum Method: String, Codable, Sendable {
        /// Each element has its position. Any app can be read.
        case frames
        /// No positions, and only apps that are signed for development.
        case audit
    }

    public let method: Method
    /// True when the device closed the first connection before its first answer.
    public let reconnected: Bool?
    /// Why the positions are not available.
    public let reason: String?

    public init(method: Method, reconnected: Bool? = nil, reason: String? = nil) {
        (self.method, self.reconnected, self.reason) = (method, reconnected, reason)
    }
}
