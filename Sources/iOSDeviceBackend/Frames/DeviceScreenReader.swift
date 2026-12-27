// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import DeviceInputProtocol
import Foundation
import SimUseCore

public struct DeviceReadError: LocalizedError, HintProviding, CodeProviding {
    public let code: String
    public let errorDescription: String?
    public let hint: String?
}

/// Reads the elements of a physical device with their positions.
public enum DeviceScreenReader {
    public struct Snapshot {
        /// The elements in the format that `ui --json` shows as `raw`.
        public let elements: Data
        public let orientation: DeviceState.Orientation?
        public let report: DeviceReadReport
    }

    /// The read with positions is not possible here. The older read can be.
    public struct Unavailable: Error {
        public let reason: String
    }

    /// The versions of iOS on which the positions were compared with those in the app.
    static let verifiedVersions: Set<String> = ["26", "27"]
    /// `frames` also reads a version that was not verified; `audit` uses the older read.
    static let methodVariable = "SIM_USE_DEVICE_READ"

    /// Reads all elements, or with `point` only the element there.
    public static func read(
        udid: String, point: CoordinatePair?, includeRaw: Bool,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws -> Snapshot {
        let method = environment[methodVariable].flatMap(DeviceReadReport.Method.init)
        guard method != .audit else { throw Unavailable(reason: "\(methodVariable) is audit") }
        guard TranslatorArchive.isAvailable else { throw Unavailable(reason: "This version of macOS cannot read the positions") }
        let state = try await state(of: udid)
        try check(state, acceptsAnyVersion: method == .frames)
        let target = try point.map { try portraitPoint($0, on: state.screen) }
        do {
            return try await read(udid: udid, address: state.connection.tunnelAddress, point: target, state: state, includeRaw: includeRaw)
        } catch let error as DeviceReadError {
            throw error
        } catch {
            throw Unavailable(reason: "The read with positions did not start: \(error.localizedDescription)")
        }
    }

    static func check(_ state: DeviceState, acceptsAnyVersion: Bool) throws {
        guard !state.isLocked else {
            throw DeviceReadError(
                code: "device_locked", errorDescription: "The device is locked. The screen was not read.",
                hint: "Unlock the device by hand, then run the command again.")
        }
        guard state.connection.transport == "wired" else {
            throw DeviceReadError(
                code: "device_not_wired", errorDescription: "The device is not connected by cable. The screen was not read.",
                hint: "Connect it with a cable, then run the command again.")
        }
        guard acceptsAnyVersion || verifiedVersions.contains(state.osVersion.components(separatedBy: ".")[0]) else {
            throw Unavailable(reason: "The positions were not verified on iOS \(state.osVersion). To use them, set \(methodVariable)=frames")
        }
    }

    static func portraitPoint(_ point: CoordinatePair, on screen: DeviceState.Screen?) throws -> CGPoint {
        let target = DevicePoint(x: point.x, y: point.y)
        // The place on a screen with an uncertain orientation is not known.
        guard let screen, !screen.isStale, let portrait = screen.portraitPoint(target) else {
            throw DeviceReadError(
                code: "stale_orientation", errorDescription: "The orientation of the screen is not known, so the point has no certain place.",
                hint: "Turn the device by 90 degrees and back, then run the command again.")
        }
        guard screen.contains(target) else {
            throw DeviceReadError(
                code: "point_off_screen",
                errorDescription: "Point (\(point.x), \(point.y)) is outside the screen, which has \(screen.width) x \(screen.height) points.", hint: nil)
        }
        return CGPoint(x: portrait.x, y: portrait.y)
    }

    private static func state(of udid: String) async throws -> DeviceState {
        do {
            async let details = info("details", udid)
            async let displays = info("displays", udid)
            async let lock = info("lockState", udid)
            return try await DeviceState(details: details, displays: displays, lockState: lock)
        } catch let failure as DeviceInputFailure {
            throw Unavailable(reason: failure.message)
        } catch {
            throw Unavailable(reason: error.localizedDescription)
        }
    }

    private static func info(_ name: String, _ udid: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(with: Result { try Devicectl.info(name, udid: udid) }) }
        }
    }

    private static func read(
        udid: String, address: String?, point: CGPoint?, state: DeviceState, includeRaw: Bool
    ) async throws -> Snapshot {
        guard let address else { throw RemoteServiceDirectory.Failure("the device has no tunnel address") }
        let (directory, descriptor) = try RemoteServiceDirectory.open(address: address)
        defer { close(descriptor) }
        guard directory.udid == udid else { throw RemoteServiceDirectory.Failure("the tunnel goes to a different device") }
        let port = try directory.port(of: TranslatorSession.serviceName)
        let (tree, webPage, reconnected) = try await tree(point: point, includeRaw: includeRaw) {
            try RemoteServiceDirectory.connect(address: address, port: port)
        }
        guard JSONSerialization.isValidJSONObject([tree]), let elements = try? JSONSerialization.data(withJSONObject: [tree]) else {
            throw DeviceReadError(
                code: "device_read_failed", errorDescription: "The screen has a value that cannot be written as JSON.", hint: nil)
        }
        return Snapshot(
            elements: elements, orientation: state.screen?.orientation,
            report: DeviceReadReport(method: .frames, reconnected: reconnected ? true : nil, webPage: webPage))
    }

    /// The device sometimes closes a new connection before its first answer.
    /// Nothing was read then, so one more try is safe.
    static func tree(
        point: CGPoint?, includeRaw: Bool, connect: () throws -> Int32
    ) async throws -> (tree: [String: Any], webPage: DeviceReadReport.WebPage?, reconnected: Bool) {
        do {
            let (tree, webPage) = try await tree(point: point, includeRaw: includeRaw, descriptor: connect())
            return (tree, webPage, false)
        } catch DTXError.connectionClosed {
            let (tree, webPage) = try await tree(point: point, includeRaw: includeRaw, descriptor: connect())
            return (tree, webPage, true)
        }
    }

    private static func tree(point: CGPoint?, includeRaw: Bool, descriptor: Int32) async throws -> FrameTreeReader.Reading {
        let session = try TranslatorSession(descriptor: descriptor)
        do {
            try session.start()
            let root = if let point { try await session.hitTest(point) } else { try await session.frontmostApplication() }
            let tree = try await tree(from: root, isPoint: point != nil, session: session, includeRaw: includeRaw)
            await session.finish()
            return tree
        } catch {
            await session.finish()
            throw error
        }
    }

    private static func tree(
        from root: AXPTranslationObject?, isPoint: Bool, session: TranslatorSession, includeRaw: Bool
    ) async throws -> FrameTreeReader.Reading {
        guard let root else {
            throw DeviceReadError(
                code: "nothing_to_read", errorDescription: isPoint ? "There is no element at this point." : "The device reports no app on the screen.",
                hint: "Look at the screen with `sim-use screenshot`.")
        }
        do {
            if let tree = try await FrameTreeReader(session: session, includeRaw: includeRaw).tree(from: root, isApp: !isPoint) { return tree }
        } catch {
            throw DeviceReadError(
                code: "device_read_failed", errorDescription: "The read of the screen stopped before its end: \(error.localizedDescription).",
                hint: "Run the command again.")
        }
        throw DeviceReadError(
            code: "device_read_failed", errorDescription: "The element went away during the read.", hint: "Run the command again.")
    }
}
