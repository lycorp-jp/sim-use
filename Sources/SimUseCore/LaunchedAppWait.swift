// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Holds back the first read after a launch until the app is in front.
///
/// The device confirms a launch when the process starts. The app before it, or
/// the home screen, stays in front for up to some seconds after that. Its screen
/// does not move, so it would pass for the first screen of the launched app.
public final class LaunchedAppWait: @unchecked Sendable {
    public struct Read<Screen> {
        public let screen: Screen
        /// The app that the read found in front.
        public let front: String
        public let isLaunchedApp: Bool
        /// An alert of the system stays until somebody answers it.
        public let isSystemAlert: Bool

        public init(screen: Screen, front: String, isLaunchedApp: Bool, isSystemAlert: Bool = false) {
            self.screen = screen
            self.front = front
            self.isLaunchedApp = isLaunchedApp
            self.isSystemAlert = isSystemAlert
        }
    }

    /// Only a launch that does not come to the front takes this long.
    public static let defaultLimit: TimeInterval = 10

    /// The app in front at the last read, when it was not the launched one.
    /// An alert of the system in front of the launched app does not count.
    public private(set) var otherApp: String?
    /// The reads before the app came.
    public private(set) var skippedReads = 0
    /// The time before the app came. It is not part of the time to come to rest.
    public private(set) var waited: TimeInterval = 0

    private var arrived = false
    private var isOver = false
    private let limit: TimeInterval
    private let isRunning: () -> Bool

    /// `isRunning` ends the wait for an app that exited.
    public init(limit: TimeInterval = defaultLimit, isRunning: @escaping () -> Bool) {
        self.limit = limit
        self.isRunning = isRunning
    }

    /// The first read that shows the app or an alert of the system, or the last one at the limit. Every read after that is one `fetch`.
    public func read<Screen>(
        now: () -> TimeInterval,
        sleep: (TimeInterval) async throws -> Void,
        pollInterval: TimeInterval = 0.25,
        fetch: () async throws -> Read<Screen>
    ) async throws -> Screen {
        let start = now()
        while true {
            let started = now()
            let read = try await fetch()
            if read.isLaunchedApp { arrived = true }
            otherApp = read.isLaunchedApp || (arrived && read.isSystemAlert) ? nil : read.front
            if isOver { return read.screen }
            if arrived || read.isSystemAlert || now() - start >= limit || !isRunning() {
                isOver = true
                waited = started - start
                return read.screen
            }
            skippedReads += 1
            try await sleep(pollInterval)
        }
    }
}
