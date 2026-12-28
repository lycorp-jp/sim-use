// SPDX-License-Identifier: Apache-2.0
import Foundation

/// What `xcrun devicectl device info` tells about a device, and the reasons
/// not to send an input to it.
public struct DeviceState: Equatable, Sendable {
    /// How the Mac reaches the device. A new tunnel has a new address.
    public struct Connection: Equatable, Sendable {
        public let transport: String
        public let tunnelAddress: String?
    }

    public struct Screen: Equatable, Sendable {
        /// Points, in the present orientation.
        public let width: Double
        public let height: Double
        public let scale: Double
        /// Nil for a rotation with an unknown name.
        public let orientation: Orientation?
        public let trust: Trust
    }

    /// Can the reported orientation of the display be used? It can stay behind
    /// after a turn, while the device and the app are correct.
    /// See docs/ai/067-device-input-helper/005-stale-orientation.md
    public enum Trust: Sendable {
        case certain
        /// Only the size of the app in front can tell.
        case needsAppSize
        case stale
    }

    /// The orientation of the interface, with the names of a simulator.
    public enum Orientation: String, Sendable {
        case portrait
        case portraitUpsideDown = "portrait-upside-down"
        case landscapeRight = "landscape-right"
        case landscapeLeft = "landscape-left"
    }

    public let connection: Connection
    public let osVersion: String
    public let isLocked: Bool
    public let screen: Screen?

    /// - Parameter displays: Nil for an input without a point.
    public init(details: Data, displays: Data?, lockState: Data) throws {
        let details = try Self.decode(Details.self, details, "details").properties
        connection = Connection(
            transport: details.connection.transportType ?? "none", tunnelAddress: details.connection.tunnelIPAddressString)
        osVersion = details.software.osVersionNumber.stringValue
        isLocked = try Self.decode(LockState.self, lockState, "lockState").passcodeRequired
        screen = try displays.map {
            try Self.screen(Self.decode(Displays.self, $0, "displays"), isPad: details.hardware.deviceType == "iPad")
        }
    }

    public static func connection(details: Data) throws -> Connection {
        let connection = try decode(Details.self, details, "details").properties.connection
        return Connection(transport: connection.transportType ?? "none", tunnelAddress: connection.tunnelIPAddressString)
    }

    /// The process ID of `dtuhidd`, which takes the input on the device.
    public static func inputServicePID(processes: Data) throws -> Int? {
        try decode(Processes.self, processes, "processes").runningProcesses
            .first { $0.executable?.hasSuffix("/dtuhidd") == true }?.processIdentifier
    }

    public func refusal(of request: DeviceInputRequest) -> DeviceInputFailure? {
        guard connection.transport == "wired" else {
            return DeviceInputFailure(
                .notWired, "The device is not connected by cable. No input was sent.",
                hint: "Connect it with a cable, then run the command again.")
        }
        guard !isLocked else {
            return DeviceInputFailure(
                .deviceLocked, "The device is locked. No input was sent.",
                hint: "Unlock the device by hand, then run the command again.")
        }
        guard let screen, !request.points.isEmpty else { return nil }
        if screen.trust == .needsAppSize, request.frontAppSize == nil {
            return DeviceInputFailure(.orientationUnconfirmed, "The orientation of the screen is not confirmed. No input was sent.")
        }
        guard screen.isCertain(appSize: request.frontAppSize) else {
            return .staleOrientation(screen.doubt(appSize: request.frontAppSize))
        }
        for point in request.points where !screen.contains(point) {
            let size = "\(DeviceSize(width: screen.width, height: screen.height).text) points"
            return DeviceInputFailure(
                .pointOffScreen,
                "Point (\(point.x.short), \(point.y.short)) is outside the screen, which has \(size). No input was sent.",
                hint: "Coordinates are points. Divide a pixel position in a screenshot by \(screen.scale.short).")
        }
        return nil
    }

    private static func screen(_ displays: Displays, isPad: Bool) throws -> Screen {
        guard let display = displays.displays.first(where: \.primary), display.bounds.count == 2,
              display.bounds[1].count == 2, display.pointScale > 0
        else { throw DeviceInputFailure(.deviceUnreadable, "The device did not report its screen.") }
        let size = display.bounds[1].map { $0 / display.pointScale }
        let isTurned = ["rot90", "rot270"].contains(display.currentOrientation)
        return Screen(
            width: isTurned ? size[1] : size[0], height: isTurned ? size[0] : size[1], scale: display.pointScale,
            orientation: orientation(display.currentOrientation, isPad: isPad),
            trust: trust(orientation(display.currentOrientation, isPad: isPad), displays.orientation, isPad: isPad))
    }

    /// The panel of an iPad is mounted a quarter of a turn away from that of an iPhone.
    private static func orientation(_ display: String, isPad: Bool) -> Orientation? {
        switch display {
        case "rot0": isPad ? .landscapeRight : .portrait
        case "rot90": isPad ? .portrait : .landscapeLeft
        case "rot180": isPad ? .landscapeLeft : .portraitUpsideDown
        case "rot270": isPad ? .portraitUpsideDown : .landscapeRight
        default: nil
        }
    }

    /// `device` keeps the last orientation of a device that lies flat.
    private static func trust(_ display: Orientation?, _ device: Displays.Orientation, isPad: Bool) -> Trust {
        // In the order of a turn. The names of a device and of an interface in landscape are opposite.
        let turns: [(device: String, interface: Orientation)] = [
            ("portrait", .portrait), ("landscapeLeft", .landscapeRight),
            ("portraitUpsideDown", .portraitUpsideDown), ("landscapeRight", .landscapeLeft),
        ]
        guard let shown = turns.firstIndex(where: { $0.interface == display }),
              let held = turns.firstIndex(where: { $0.device == device.currentDeviceNonFlatOrientation })
        else { return .needsAppSize }
        switch (shown - held + 4) % 4 {
        case 0: return .certain
        // An iPhone does not turn upside down, and with the rotation lock on, a
        // display does not follow the device. The app has the same size both ways.
        case 2: return isPad && !device.currentDeviceOrientationLocked ? .stale : .certain
        // Usual for an app that does not turn.
        default: return .needsAppSize
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data, _ name: String) throws -> T {
        do {
            return try JSONDecoder().decode(Response<T>.self, from: data).result
        } catch {
            throw DeviceInputFailure(.deviceUnreadable, "`devicectl device info \(name)` gave an answer that sim-use cannot read: \(error)")
        }
    }

    private struct Response<T: Decodable>: Decodable { let result: T }

    private struct Details: Decodable {
        struct Properties: Decodable {
            let connection: Connection
            let hardware: Hardware
            let software: Software
        }
        struct Connection: Decodable {
            let transportType: String?
            let tunnelIPAddressString: String?
        }
        struct Hardware: Decodable { let deviceType: String }
        struct Software: Decodable { let osVersionNumber: Version }
        struct Version: Decodable { let stringValue: String }
        let properties: Properties
    }

    private struct Processes: Decodable {
        struct Item: Decodable {
            let executable: String?
            let processIdentifier: Int
        }
        let runningProcesses: [Item]
    }

    private struct LockState: Decodable { let passcodeRequired: Bool }

    private struct Displays: Decodable {
        struct Display: Decodable {
            let primary: Bool
            let bounds: [[Double]]
            let pointScale: Double
            let currentOrientation: String
        }
        struct Orientation: Decodable {
            let currentDeviceNonFlatOrientation: String
            let currentDeviceOrientationLocked: Bool
        }
        let displays: [Display]
        let orientation: Orientation
    }
}

extension DeviceState.Screen {
    /// The same place in the axes of the screen in portrait.
    public func portraitPoint(_ point: DevicePoint) -> DevicePoint? {
        switch orientation {
        case .portrait: point
        case .portraitUpsideDown: DevicePoint(x: width - point.x, y: height - point.y)
        case .landscapeRight: DevicePoint(x: height - point.y, y: point.x)
        case .landscapeLeft: DevicePoint(x: point.y, y: width - point.x)
        case nil: nil
        }
    }

    /// An app that covers the screen has its shape, also with a zoomed display.
    /// One in a window of another shape tells nothing.
    public func isCertain(appSize: DeviceSize?) -> Bool {
        switch trust {
        case .certain: return true
        case .stale: return false
        case .needsAppSize:
            guard let appSize, appSize.width > 0, appSize.height > 0 else { return false }
            return abs(appSize.width / appSize.height / (width / height) - 1) < 0.01
        }
    }

    /// Why `isCertain` is false.
    public func doubt(appSize: DeviceSize?) -> String {
        guard trust == .needsAppSize else { return "The device reports two opposite orientations" }
        let screen = "The device reports a screen of \(DeviceSize(width: width, height: height).text) points"
        guard let appSize else { return "\(screen), and this could not be compared with the app in front" }
        return "\(screen), but the app in front has \(appSize.text)"
    }

    public func contains(_ point: DevicePoint) -> Bool {
        point.x >= 0 && point.y >= 0 && point.x <= width && point.y <= height
    }
}

extension DeviceSize {
    var text: String { "\(width.short) x \(height.short)" }
}

private extension Double {
    var short: String {
        formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US")))
    }
}
