// SPDX-License-Identifier: Apache-2.0
import Foundation

/// One input on one device. Coordinates are points of the screen in its
/// present orientation, with the origin at the top left.
public struct DeviceInputRequest: Codable, Equatable, Sendable {
    public enum Input: Codable, Equatable, Sendable {
        case tap(DevicePoint, hold: Double?)
        case swipe(from: DevicePoint, to: DevicePoint, duration: Double, delta: Double)
        /// Two fingers on a horizontal line. Each starts at `radius` from `center`
        /// and ends at `radius * scale`.
        case pinch(center: DevicePoint, radius: Double, scale: Double, duration: Double)
        case home
        case keyboard(DeviceKeyboard)
    }

    public let udid: String
    public let input: Input
    /// The size of the app in front, for a device whose orientation is not certain.
    public var frontAppSize: DeviceSize?

    public init(udid: String, input: Input, frontAppSize: DeviceSize? = nil) {
        self.udid = udid
        self.input = input
        self.frontAppSize = frontAppSize
    }

    public var points: [DevicePoint] {
        switch input {
        case .tap(let point, _): [point]
        case .swipe(let start, let end, _, _): [start, end]
        case .pinch(let center, let radius, let scale, _):
            [center.x - radius * max(1, scale), center.x + radius * max(1, scale)].map { DevicePoint(x: $0, y: center.y) }
        case .home, .keyboard: []
        }
    }
}

public struct DevicePoint: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// In points.
public struct DeviceSize: Codable, Equatable, Sendable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// The one line that sim-use-device-input writes to stdout.
public struct DeviceInputReply: Codable, Equatable, Sendable {
    public var ok: Bool
    public var version: String
    public var failure: DeviceInputFailure?
    public var coreDevice: String?
    public var osVersion: String?
    /// The process on the device that took the input. Nil when it is not known.
    public var inputServicePID: Int?
    /// Nil when the helper ran for this input only.
    public var resident: ResidentInput.Status?

    public init(
        failure: DeviceInputFailure? = nil, coreDevice: String? = nil, osVersion: String? = nil, inputServicePID: Int? = nil
    ) {
        ok = failure == nil
        version = DeviceInputProtocol.version
        self.failure = failure
        self.coreDevice = coreDevice
        self.osVersion = osVersion
        self.inputServicePID = inputServicePID
    }
}

public struct DeviceInputFailure: Error, Codable, Equatable, Sendable {
    /// Stable names: scripts read them as `code` in the `--json` error.
    public enum Code: String, Codable, Sendable {
        case usage
        case versionMismatch = "version_mismatch"
        case unsupportedHost = "unsupported_host"
        case helperMissing = "helper_missing"
        case deviceUnreadable = "device_unreadable"
        case serviceStuck = "device_service_stuck"
        case deviceLocked = "device_locked"
        case notWired = "device_not_wired"
        case staleOrientation = "stale_orientation"
        /// Only between the two programs: nothing was sent, and the caller must
        /// give the size of the app in front.
        case orientationUnconfirmed = "orientation_unconfirmed"
        case pointOffScreen = "point_off_screen"
        case inputFailed = "input_failed"
        /// Only between the two programs: this helper process cannot reach the
        /// device any more. Nothing was sent, so a new process can send it.
        case helperOutdated = "helper_outdated"
        /// The input can have arrived in part. Do not send it again unseen.
        case outcomeUnknown = "outcome_unknown"
    }

    public let code: Code
    public let message: String
    public let hint: String?

    public init(_ code: Code, _ message: String, hint: String? = nil) {
        self.code = code
        self.message = message
        self.hint = hint
    }

    /// To report an iPad as flat repairs its display, and the app does not turn.
    public static func staleOrientation(_ doubt: String) -> Self {
        Self(.staleOrientation, "\(doubt), so the place of a point is not known. No input was sent.",
             hint: "On an iPad, run `xcrun devicectl device orientation set faceUp --device <UDID>` and wait 2 seconds, or turn the device by 90 degrees and back. Then run the command again.")
    }

    public static func outcomeUnknown(_ reason: String) -> Self {
        Self(.outcomeUnknown, "The result of the input is unknown: \(reason)",
             hint: "Look at the screen before you send it again, for example with `sim-use screenshot`.")
    }
}
