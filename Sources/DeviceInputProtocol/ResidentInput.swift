// SPDX-License-Identifier: Apache-2.0

/// Decides if a helper process that stays can send its next input.
///
/// When `dtuhidd` starts again on the device, a process that used it before
/// loses each later input, and CoreDevice still reports success. Only a new
/// process repairs that.
/// Measurements: docs/ai/067-device-input-helper/003-resident-helper.md
public struct ResidentInput: Equatable, Sendable {
    /// What sim-use must know about the process that answered.
    public struct Status: Codable, Equatable, Sendable {
        public let pid: Int32
        /// The process is new to the input service. Each one makes it slower.
        public let isFirstInput: Bool
        /// False when sim-use must stop this process.
        public let isReusable: Bool

        public init(pid: Int32, isFirstInput: Bool, isReusable: Bool) {
            self.pid = pid
            self.isFirstInput = isFirstInput
            self.isReusable = isReusable
        }
    }

    private struct Link: Equatable {
        let connection: DeviceState.Connection
        let servicePID: Int
    }

    /// What the last successful input used. Nil before the first one.
    private var link: Link?
    private var isBroken = false

    public init() {}

    /// The process of the input service must be the same as before.
    public var needsServiceCheck: Bool { link != nil }

    /// Before an input. `servicePID` is nil when the service does not run, or
    /// when that is not known.
    public func refusal(connection: DeviceState.Connection, servicePID: Int?) -> DeviceInputFailure? {
        guard !isBroken else { return Self.outdated }
        guard let link else { return nil }
        return link.connection == connection && link.servicePID == servicePID ? nil : Self.outdated
    }

    /// After an input that CoreDevice reported as sent.
    /// The first input starts the service, so it must run now.
    public func loss(servicePID: Int?) -> DeviceInputFailure? {
        guard let servicePID else {
            return .outcomeUnknown("The input service of the device was not found after the input.")
        }
        guard let link, link.servicePID != servicePID else { return nil }
        return .outcomeUnknown("The input service of the device stopped while the input was sent.")
    }

    public mutating func succeeded(connection: DeviceState.Connection, servicePID: Int, pid: Int32) -> Status {
        let isFirst = link == nil
        link = Link(connection: connection, servicePID: servicePID)
        return Status(pid: pid, isFirstInput: isFirst, isReusable: true)
    }

    public mutating func failed(_ failure: DeviceInputFailure, pid: Int32) -> Status {
        switch failure.code {
        case .outcomeUnknown, .inputFailed, .helperOutdated: isBroken = true
        default: break
        }
        // A process that has not sent anything is not worth keeping.
        return Status(pid: pid, isFirstInput: false, isReusable: link != nil && !isBroken)
    }

    private static let outdated = DeviceInputFailure(
        .helperOutdated, "The connection to the input service of the device is old. No input was sent.",
        hint: "Run the command again.")
}
