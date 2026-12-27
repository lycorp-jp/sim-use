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
        /// The device or its connection failed. The read can be possible the next time.
        var isFault = false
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
        let state = try await readableState(of: udid, environment: environment)
        let target = try point.map { try portraitPoint($0, on: state.screen) }
        return try await withService(of: udid, state: state) { connect in
            let (reading, reconnected) = try await tree(point: target, includeRaw: includeRaw, connect: connect)
            return try Snapshot(reading, state: state, reconnected: reconnected)
        }
    }

    /// Reads all elements, and then asks which element is at the point that
    /// `choose` takes from them. Both belong to the same screen.
    public static func read(
        udid: String, environment: [String: String] = ProcessInfo.processInfo.environment,
        choose: (Snapshot) throws -> CoordinatePair
    ) async throws -> (snapshot: Snapshot, hit: Data?) {
        try await beforeTouch {
            let state = try await readableState(of: udid, environment: environment)
            return try await withService(of: udid, state: state) { try await read(state: state, connect: $0, choose: choose) }
        }
    }

    /// `ui` can use the older channel after each failure. An action cannot: that
    /// channel finds the element again, on a screen that nobody compared.
    static func beforeTouch<T>(_ read: () async throws -> T) async throws -> T {
        do { return try await read() } catch let unavailable as Unavailable where unavailable.isFault {
            throw DeviceReadError(
                code: "device_unreadable", errorDescription: "\(unavailable.reason). Nothing was sent.",
                hint: "Run the command again. `sim-use ios-device tap` does not need this read, but it sends an accessibility action and not a touch.")
        }
    }

    static func read(
        state: DeviceState, connect: () throws -> Int32, choose: (Snapshot) throws -> CoordinatePair
    ) async throws -> (snapshot: Snapshot, hit: Data?) {
        try await withSession(connect: connect, first: { try await $0.frontmostApplication() }, body: { session, root, reconnected in
            let reader = FrameTreeReader(session: session, includeRaw: false)
            let snapshot = try Snapshot(
                try await tree(from: root, isPoint: false, reader: reader), state: state, reconnected: reconnected)
            // A missing element can have the name of the target, and the hit test cannot tell that.
            guard snapshot.report.webPage?.isComplete != false else {
                throw DeviceReadError(
                    code: "web_page_incomplete",
                    errorDescription: "Not all elements of the web page could be checked, so the target can be a different one than you mean. Nothing was sent.",
                    hint: "Run the command again. If it fails again, take the point from `sim-use screenshot` and use `sim-use tap --point`.")
            }
            let point = try portraitPoint(try choose(snapshot), on: state.screen)
            let hit = try await readFully { () -> [String: Any]? in
                guard let element = try await session.hitTest(point) else { return nil }
                return try await reader.element(element)
            }
            return (snapshot, try hit.map(json))
        }).0
    }

    private static func readableState(of udid: String, environment: [String: String]) async throws -> DeviceState {
        let method = environment[methodVariable].flatMap(DeviceReadReport.Method.init)
        guard method != .audit else { throw Unavailable(reason: "\(methodVariable) is audit") }
        guard TranslatorArchive.isAvailable else { throw Unavailable(reason: "This version of macOS cannot read the positions") }
        let state = try await state(of: udid)
        try check(state, acceptsAnyVersion: method == .frames)
        return state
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
            throw Unavailable(reason: failure.message, isFault: true)
        } catch {
            throw Unavailable(reason: error.localizedDescription, isFault: true)
        }
    }

    private static func info(_ name: String, _ udid: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(with: Result { try Devicectl.info(name, udid: udid) }) }
        }
    }

    /// Gives `body` a way to connect to the service.
    private static func withService<T>(
        of udid: String, state: DeviceState, _ body: (() throws -> Int32) async throws -> T
    ) async throws -> T {
        do {
            guard let address = state.connection.tunnelAddress else { throw RemoteServiceDirectory.Failure("the device has no tunnel address") }
            let (directory, descriptor) = try RemoteServiceDirectory.open(address: address)
            defer { close(descriptor) }
            guard directory.udid == udid else { throw RemoteServiceDirectory.Failure("the tunnel goes to a different device") }
            guard let port = try? directory.port(of: TranslatorSession.serviceName) else {
                throw Unavailable(reason: "The device does not offer the service that gives the positions")
            }
            return try await body { try RemoteServiceDirectory.connect(address: address, port: port) }
        } catch let error where error is RemoteServiceDirectory.Failure || error is DTXError {
            throw Unavailable(reason: "The read with positions did not start: \(error.localizedDescription)", isFault: true)
        }
    }

    static func tree(
        point: CGPoint?, includeRaw: Bool, connect: () throws -> Int32
    ) async throws -> (reading: FrameTreeReader.Reading, reconnected: Bool) {
        try await withSession(connect: connect, first: {
            if let point { try await $0.hitTest(point) } else { try await $0.frontmostApplication() }
        }, body: { session, root, _ in
            try await tree(from: root, isPoint: point != nil, reader: FrameTreeReader(session: session, includeRaw: includeRaw))
        })
    }

    /// The device sometimes closes a new connection before it answers `first`.
    /// Nothing was read then, so one more try is safe.
    private static func withSession<T>(
        connect: () throws -> Int32, first: (TranslatorSession) async throws -> AXPTranslationObject?,
        body: (TranslatorSession, AXPTranslationObject?, _ reconnected: Bool) async throws -> T
    ) async throws -> (T, reconnected: Bool) {
        var reconnected = false
        while true {
            let session = try TranslatorSession(descriptor: connect())
            let root: AXPTranslationObject?
            do {
                try session.start()
                root = try await first(session)
            } catch {
                await session.finish()
                if case DTXError.connectionClosed = error, !reconnected {
                    reconnected = true
                    continue
                }
                throw Unavailable(reason: "The read with positions did not start: \(error.localizedDescription)", isFault: true)
            }
            do {
                let result = try await body(session, root, reconnected)
                await session.finish()
                return (result, reconnected)
            } catch {
                await session.finish()
                throw error
            }
        }
    }

    private static func tree(
        from root: AXPTranslationObject?, isPoint: Bool, reader: FrameTreeReader
    ) async throws -> FrameTreeReader.Reading {
        guard let root else {
            throw DeviceReadError(
                code: "nothing_to_read", errorDescription: isPoint ? "There is no element at this point." : "The device reports no app on the screen.",
                hint: "Look at the screen with `sim-use screenshot`.")
        }
        guard let reading = try await readFully({ try await reader.tree(from: root, isApp: !isPoint) }) else {
            throw DeviceReadError(
                code: "device_read_failed", errorDescription: "The element went away during the read.", hint: "Run the command again.")
        }
        return reading
    }

    private static func readFully<T>(_ read: () async throws -> T) async throws -> T {
        do { return try await read() } catch {
            throw DeviceReadError(
                code: "device_read_failed", errorDescription: "The read of the screen stopped before its end: \(error.localizedDescription).",
                hint: "Run the command again.")
        }
    }

    fileprivate static func json(_ element: [String: Any]) throws -> Data {
        guard JSONSerialization.isValidJSONObject(element), let data = try? JSONSerialization.data(withJSONObject: element) else {
            throw DeviceReadError(
                code: "device_read_failed", errorDescription: "The screen has a value that cannot be written as JSON.", hint: nil)
        }
        return data
    }
}

private extension DeviceScreenReader.Snapshot {
    init(_ reading: FrameTreeReader.Reading, state: DeviceState, reconnected: Bool) throws {
        self.init(
            elements: Data("[".utf8) + (try DeviceScreenReader.json(reading.tree)) + Data("]".utf8),
            // The device reports two opposite orientations, and nothing tells which one is right.
            orientation: state.screen.flatMap { $0.isStale ? nil : $0.orientation },
            report: DeviceReadReport(method: .frames, reconnected: reconnected ? true : nil, webPage: reading.webPage))
    }
}
