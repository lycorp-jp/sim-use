// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import DeviceInputProtocol
import Foundation
import os
import SimUseCore

public struct DeviceReadError: LocalizedError, HintProviding, CodeProviding {
    public let code: String
    public let errorDescription: String?
    public let hint: String?

    /// The read was complete, but the app in front has nothing below it.
    public static func noElements(app: String) -> Self {
        DeviceReadError(
            code: "nothing_to_read", errorDescription: "The app in front\(app.isEmpty ? "" : " (\(app))") gives no elements.",
            hint: "Look at the screen with `sim-use screenshot`. If it still loads, wait and run `ui` again. To touch something that you see, use `tap --point`.")
    }
}

/// Reads the elements of a physical device with their positions.
public enum DeviceScreenReader {
    public struct Snapshot {
        /// The elements in the format that `ui --json` shows as `raw`.
        public let elements: Data
        public let orientation: DeviceState.Orientation?
        public let report: DeviceReadReport
        /// Equal to that of a `Movement` when the screen did not change between them.
        public let digest: Int

        /// False when visible elements of a web page can be missing.
        public var isComplete: Bool { report.webPage?.isComplete != false }
    }

    /// A fast read that only shows whether the screen moves.
    public struct Movement: Sendable {
        /// Of the place, name, value and state of each element that the device lists.
        public let digest: Int
        public let hasWebPage: Bool
        public let appLabel: String
        public let count: Int
    }

    /// The read with positions is not possible here. The older read can be.
    public struct Unavailable: Error {
        public let reason: String
        /// The device or its connection failed. The read can be possible the next time.
        public internal(set) var isFault = false
        /// The service took the connection, but does not answer: it can wait
        /// without end for an app that iOS suspended.
        /// See "The service of the device can stop to answer" in docs/ai/070-device-ui-with-frames/002-actions.md
        public internal(set) var isServiceStuck = false

        public var failure: DeviceReadError {
            DeviceReadError(code: isServiceStuck ? "device_service_stuck" : "device_unreadable", errorDescription: "\(reason).", hint: hint)
        }

        public var hint: String {
            isServiceStuck
                ? "Open the app that was in front before this one for 10 seconds, so that the service can go on. Then open the app that you want again, and look at its `ui` before you repeat an action. If this does not help, see \"Positions in ui\" in the README."
                : "Run the command again."
        }
    }

    /// The versions of iOS on which the positions were compared with those in the app.
    static let verifiedVersions: Set<String> = ["26", "27"]
    /// `frames` also reads a version that was not verified; `audit` uses the older read.
    static let methodVariable = "SIM_USE_DEVICE_READ"

    /// A read did not end in the time that the caller gave.
    public struct TimeIsOver: Error {}

    /// Reads all elements, or with `point` only the element there.
    public static func read(
        udid: String, point: CoordinatePair?, includeRaw: Bool,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws -> Snapshot {
        let state = try await readableState(environment: environment) { try Devicectl.info($0, udid: udid) }
        func target(appSize: DeviceSize? = nil) throws -> CGPoint? {
            try point.map { try portraitPoint($0, on: state.screen, appSize: appSize) }
        }
        let needsAppSize = point != nil && state.screen?.trust == .needsAppSize
        let known = needsAppSize ? nil : try target()
        return try await withService(of: udid, state: state) { connect in
            let appSize = needsAppSize ? try await frontAppSize(connect: connect) : nil
            let (reading, reconnected) = try await tree(
                point: known ?? target(appSize: appSize), includeRaw: includeRaw, screen: state.screen, connect: connect)
            return try Snapshot(reading, state: state, appSize: appSize ?? size(in: reading.tree), reconnected: reconnected)
        }
    }

    /// The size of the app in front, in the orientation that it really has.
    static func frontAppSize(of udid: String) async throws -> DeviceSize {
        guard TranslatorArchive.isAvailable else { throw Unavailable(reason: "This version of macOS cannot read the positions") }
        let state = try await state(until: nil) { try Devicectl.info($0, udid: udid) }
        try check(state, acceptsAnyVersion: true)
        return try await withService(of: udid, state: state) { try await frontAppSize(connect: $0) }
    }

    private static func frontAppSize(connect: @escaping TranslatorService.Connect) async throws -> DeviceSize {
        try await withSession(connect: connect, first: { try await $0.frontmostApplication() }, body: { session, app, _ in
            try await size(of: app, reader: FrameTreeReader(session: session, includeRaw: false))
        }).0
    }

    private static func size(of app: AXPTranslationObject?, reader: FrameTreeReader) async throws -> DeviceSize {
        let app = try await read(app, isPoint: false) { try await reader.element($0) }
        guard let size = size(in: app) else {
            throw DeviceReadError(
                code: "device_read_failed", errorDescription: "The app on the screen does not give its size.", hint: "Run the command again.")
        }
        return size
    }

    private static func size(in element: [String: Any]) -> DeviceSize? {
        guard let frame = element["frame"] as? [String: CGFloat], let width = frame["width"], let height = frame["height"],
              width > 0, height > 0 else { return nil }
        return DeviceSize(width: width, height: height)
    }

    /// Gives `body` the screen of the device, to read it as often as it needs.
    /// Throws `TimeIsOver` when the state of the device is not known at `end`.
    public static func withScreen<T>(
        of udid: String, until end: ContinuousClock.Instant? = nil, environment: [String: String] = ProcessInfo.processInfo.environment,
        _ body: (Screen) async throws -> T
    ) async throws -> T {
        try await withScreen(of: udid, until: end, environment: environment, info: { try Devicectl.info($0, udid: udid) }, body)
    }

    static func withScreen<T>(
        of udid: String, until end: ContinuousClock.Instant?, environment: [String: String], info: @escaping Info, _ body: (Screen) async throws -> T
    ) async throws -> T {
        let state = try await readableState(until: end, environment: environment, info: info)
        return try await withService(of: udid, state: state) { connect in
            try await body(Screen(state: state, connect: connect) { try await readableState(until: $0, environment: environment, info: info) })
        }
    }

    /// The size of the screen in points, in its present orientation.
    public static func screenSize(of udid: String) async throws -> (width: Double, height: Double) {
        let state = try await state(until: nil) { try Devicectl.info($0, udid: udid) }
        try check(state, acceptsAnyVersion: true)
        guard let screen = state.screen else { throw Unavailable(reason: "The device did not report its screen", isFault: true) }
        return (screen.width, screen.height)
    }

    /// The screen of one device, for a command that reads it more than one time.
    public final class Screen {
        private var state: DeviceState
        private let connect: TranslatorService.Connect
        private let currentState: (_ end: ContinuousClock.Instant?) async throws -> DeviceState
        private var lastApp: pid_t?

        init(
            state: DeviceState, connect: @escaping TranslatorService.Connect,
            currentState: @escaping (_ end: ContinuousClock.Instant?) async throws -> DeviceState
        ) {
            (self.state, self.connect, self.currentState) = (state, connect, currentState)
        }

        /// All requests of `body` go to the app that is in front at the start.
        /// A new session for each read is faster: after 0.75 seconds the device
        /// starts to send the whole tree by itself, and this slows its answers.
        /// Throws `TimeIsOver` at `end`, or a moment later because the device
        /// must know that the session ends.
        public func session<T>(until end: ContinuousClock.Instant? = nil, _ body: (Session) async throws -> T) async throws -> T {
            try await withSession(connect: connect, until: end, first: { try await $0.frontmostApplication() }, body: { translator, app, reconnected in
                // Also the lock screen is another app, and the state is from the time before it.
                if let lastApp, lastApp != app?.pid { state = try await currentState(end) }
                lastApp = app?.pid
                return try await body(Session(translator: translator, app: app, state: state, reconnected: reconnected))
            }).0
        }
    }

    /// One session with the device.
    public struct Session {
        let translator: TranslatorSession
        let app: AXPTranslationObject?
        let state: DeviceState
        let reconnected: Bool


        /// The process of the app in front.
        public var appPID: Int? { app.map { Int($0.pid) } }

        private var reader: FrameTreeReader { FrameTreeReader(session: translator, includeRaw: false, screen: state.screen) }

        public func snapshot() async throws -> Snapshot {
            let reading = try await tree(from: app, reader: reader)
            return try Snapshot(reading, state: state, appSize: size(in: reading.tree), reconnected: reconnected)
        }

        public func movement() async throws -> Movement {
            try await read(app, isPoint: false) { try await reader.movement(from: $0) }
        }

        /// A read to choose a target from. A missing element can have the name of
        /// the target, and a hit test cannot tell that.
        public func completeSnapshot() async throws -> Snapshot {
            let snapshot = try await snapshot()
            guard snapshot.isComplete else {
                throw DeviceReadError(
                    code: "web_page_incomplete",
                    errorDescription: "Not all elements of the web page could be checked, so the target can be a different one than you mean. Nothing was sent.",
                    hint: "Run the command again. If it fails again, take the point from `sim-use screenshot` and use `sim-use tap --point`.")
            }
            return snapshot
        }

        /// The element that gets a touch at `point`, without its children.
        public func element(at point: CoordinatePair) async throws -> Data? {
            let appSize = state.screen?.trust == .needsAppSize ? try await size(of: app, reader: reader) : nil
            let point = try portraitPoint(point, on: state.screen, appSize: appSize)
            let hit = try await readFully { () -> [String: Any]? in
                guard let element = try await translator.hitTest(point) else { return nil }
                return try await reader.element(element, foundAt: point)
            }
            return try hit.map(json)
        }

        /// Nil when the device does not name a text field that gets the keys of a keyboard.
        public func editingField() async throws -> EditingField? {
            guard let app else { return nil }
            guard let field = try await readFully({ try await EditingFieldReader(reader: reader).field(of: app) }) else { return nil }
            return EditingField(
                app: Int(app.pid), element: try json(field.values), identity: field.element.objectID, isEmpty: field.isEmpty)
        }
    }

    /// `ui` can use the older channel after each failure. An action cannot: that
    /// channel finds the element again, on a screen that nobody compared.
    public static func beforeTouch<T>(_ read: () async throws -> T) async throws -> T {
        do { return try await read() } catch let unavailable as Unavailable where unavailable.isFault {
            throw DeviceReadError(
                code: unavailable.failure.code, errorDescription: "\(unavailable.reason). Nothing was sent.",
                hint: "\(unavailable.hint) `sim-use ios-device tap` does not need this read, but it sends an accessibility action and not a touch.")
        }
    }

    /// Gives one of the answers of `devicectl` about a device.
    typealias Info = (_ name: String) throws -> Data

    private static func readableState(
        until end: ContinuousClock.Instant? = nil, environment: [String: String], info: @escaping Info
    ) async throws -> DeviceState {
        let method = environment[methodVariable].flatMap(DeviceReadReport.Method.init)
        guard method != .audit else { throw Unavailable(reason: "\(methodVariable) is audit") }
        guard TranslatorArchive.isAvailable else { throw Unavailable(reason: "This version of macOS cannot read the positions") }
        let state = try await state(until: end, info: info)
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

    static func portraitPoint(_ point: CoordinatePair, on screen: DeviceState.Screen?, appSize: DeviceSize? = nil) throws -> CGPoint {
        let target = DevicePoint(x: point.x, y: point.y)
        // The place on a screen with an uncertain orientation is not known.
        guard let screen, screen.isCertain(appSize: appSize), let portrait = screen.portraitPoint(target) else {
            let failure = DeviceInputFailure.staleOrientation(
                screen?.doubt(appSize: appSize) ?? "The device did not report its screen")
            throw DeviceReadError(code: failure.code.rawValue, errorDescription: failure.message, hint: failure.hint)
        }
        guard screen.contains(target) else {
            throw DeviceReadError(
                code: "point_off_screen",
                errorDescription: "Point (\(point.x), \(point.y)) is outside the screen, which has \(screen.width) x \(screen.height) points.", hint: nil)
        }
        return CGPoint(x: portrait.x, y: portrait.y)
    }

    private static func state(until end: ContinuousClock.Instant?, info: @escaping Info) async throws -> DeviceState {
        do {
            async let details = blocking(until: end) { try info("details") }
            async let displays = blocking(until: end) { try info("displays") }
            async let lock = blocking(until: end) { try info("lockState") }
            return try await DeviceState(details: details, displays: displays, lockState: lock)
        } catch let error as TimeIsOver {
            throw error
        } catch let failure as DeviceInputFailure {
            throw Unavailable(reason: failure.message, isFault: true)
        } catch {
            throw Unavailable(reason: error.localizedDescription, isFault: true)
        }
    }

    /// Runs `work`, which stops its thread, and throws `TimeIsOver` when it has
    /// not ended at `end`. It then goes on, and `late` gets its result.
    private static func blocking<T>(
        until end: ContinuousClock.Instant?, late: @escaping (T) -> Void = { _ in }, _ work: @escaping () throws -> T
    ) async throws -> T {
        try checkTime(end)
        return try await withCheckedThrowingContinuation { continuation in
            let isOpen = OSAllocatedUnfairLock(initialState: true)
            func close() -> Bool {
                isOpen.withLock { isOpen in
                    defer { isOpen = false }
                    return isOpen
                }
            }
            DispatchQueue.global().async {
                let result = Result { try work() }
                if close() { return continuation.resume(with: result) }
                if case .success(let value) = result { late(value) }
            }
            guard let end else { return }
            DispatchQueue.global().asyncAfter(deadline: .now() + (end - .now) / .seconds(1)) {
                if close() { continuation.resume(throwing: TimeIsOver()) }
            }
        }
    }

    private static func checkTime(_ end: ContinuousClock.Instant?) throws {
        if let end, end <= .now { throw TimeIsOver() }
    }

    /// Gives `body` a way to connect to the service.
    private static func withService<T>(
        of udid: String, state: DeviceState, _ body: (@escaping TranslatorService.Connect) async throws -> T
    ) async throws -> T {
        guard let address = state.connection.tunnelAddress else {
            throw Unavailable(reason: "The read with positions did not start: the device has no tunnel address", isFault: true)
        }
        let service = TranslatorService(udid: udid, address: address)
        do {
            return try await body { try service.connect(isRetry: $0) }
        } catch let error where error is RemoteServiceDirectory.Failure || error is DTXError {
            service.forget()
            throw Unavailable(didNotStart: error)
        } catch let unavailable as Unavailable where unavailable.isFault {
            service.forget()
            throw unavailable
        }
    }

    static func tree(
        point: CGPoint?, includeRaw: Bool, screen: DeviceState.Screen? = nil, connect: @escaping TranslatorService.Connect
    ) async throws -> (reading: FrameTreeReader.Reading, reconnected: Bool) {
        try await withSession(connect: connect, first: {
            if let point { try await $0.hitTest(point) } else { try await $0.frontmostApplication() }
        }, body: { session, root, _ in
            try await tree(from: root, foundAt: point, reader: FrameTreeReader(session: session, includeRaw: includeRaw, screen: screen))
        })
    }

    /// The device sometimes closes a new connection before it answers `first`.
    /// Nothing was read then, so one more try is safe.
    private static func withSession<T>(
        connect: @escaping TranslatorService.Connect, until end: ContinuousClock.Instant? = nil, first: (TranslatorSession) async throws -> AXPTranslationObject?,
        body: (TranslatorSession, AXPTranslationObject?, _ reconnected: Bool) async throws -> T
    ) async throws -> (T, reconnected: Bool) {
        var reconnected = false
        while true {
            let isRetry = reconnected
            let descriptor = try await blocking(until: end, late: { close($0) }) { try connect(isRetry) }
            let session = try TranslatorSession(descriptor: descriptor, until: end)
            let root: AXPTranslationObject?
            do {
                try session.start()
                root = try await first(session)
            } catch {
                await session.finish()
                if case TranslatorSessionError.timeIsOver = error { throw TimeIsOver() }
                if case DTXError.connectionClosed = error, !reconnected {
                    reconnected = true
                    continue
                }
                throw Unavailable(didNotStart: error)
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
        from root: AXPTranslationObject?, foundAt point: CGPoint? = nil, reader: FrameTreeReader
    ) async throws -> FrameTreeReader.Reading {
        try await read(root, isPoint: point != nil) { try await reader.tree(from: $0, foundAt: point) }
    }

    private static func read<T>(
        _ root: AXPTranslationObject?, isPoint: Bool, _ body: (AXPTranslationObject) async throws -> T?
    ) async throws -> T {
        guard let root else {
            throw DeviceReadError(
                code: "nothing_to_read", errorDescription: isPoint ? "There is no element at this point." : "The device reports no app on the screen.",
                hint: "Look at the screen with `sim-use screenshot`.")
        }
        guard let reading = try await readFully({ try await body(root) }) else {
            throw DeviceReadError(
                code: "device_read_failed", errorDescription: "The element went away during the read.", hint: "Run the command again.")
        }
        return reading
    }

    private static func readFully<T>(_ read: () async throws -> T) async throws -> T {
        do { return try await read() } catch TranslatorSessionError.timeIsOver {
            throw TimeIsOver()
        } catch {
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
    init(_ reading: FrameTreeReader.Reading, state: DeviceState, appSize: DeviceSize?, reconnected: Bool) throws {
        self.init(
            elements: Data("[".utf8) + (try DeviceScreenReader.json(reading.tree)) + Data("]".utf8),
            // Without an orientation it is not a wrong one. The positions are right in each case.
            orientation: state.screen.flatMap { $0.isCertain(appSize: appSize) ? $0.orientation : nil },
            report: DeviceReadReport(method: .frames, reconnected: reconnected ? true : nil, webPage: reading.webPage),
            digest: reading.digest)
    }
}

extension DeviceScreenReader.Unavailable {
    init(didNotStart error: Error) {
        self.init(reason: "The read with positions did not start: \(error.localizedDescription)", isFault: true)
        if case TranslatorSessionError.noAnswer = error { isServiceStuck = true }
    }
}
