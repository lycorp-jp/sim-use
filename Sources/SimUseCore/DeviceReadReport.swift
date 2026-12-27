// SPDX-License-Identifier: Apache-2.0

/// How `ui` read the screen of a physical device.
public struct DeviceReadReport: Codable, Equatable, Sendable {
    public enum Method: String, Codable, Sendable {
        /// Each element has its position. Any app can be read.
        case frames
        /// No positions, and only apps that are signed for development.
        case audit
    }

    /// What the read changed in the list that the device gives for a web page.
    public struct WebPage: Codable, Equatable, Sendable {
        /// Visible elements that the device did not list.
        public var added = 0
        /// Listed elements that are not on the screen.
        public var removed = 0
        /// False when visible elements can be missing.
        public var isComplete = true

        public init(added: Int = 0, removed: Int = 0, isComplete: Bool = true) {
            (self.added, self.removed, self.isComplete) = (added, removed, isComplete)
        }
    }

    public let method: Method
    /// True when the device closed the first connection before its first answer.
    public let reconnected: Bool?
    /// Why the positions are not available.
    public let reason: String?
    /// Nil when the list of the device was right.
    public let webPage: WebPage?

    public init(method: Method, reconnected: Bool? = nil, reason: String? = nil, webPage: WebPage? = nil) {
        (self.method, self.reconnected, self.reason, self.webPage) = (method, reconnected, reason, webPage)
    }
}
