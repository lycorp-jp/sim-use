// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Counts what one command asked the device to do. Unlike its duration, the
/// counts do not depend on the machine or its load, so two builds can be
/// compared with them.
///
/// For measurements only: `SIM_USE_STATS=1` adds them to `--json` as `stats`,
/// and the fields can change in any release.
///
/// The counter of the running command is a task-local value. Work of another
/// task, for example a stream in the same daemon, never reaches it.
public final class OperationStats: @unchecked Sendable {
    public struct Counts: Codable, Equatable, Sendable {
        /// Reads of the whole accessibility tree.
        public var treeReads = 0
        /// Queries for the element at one point.
        public var pointReads = 0
        /// Other queries, for example the frame of the app or the keyboard state.
        public var otherReads = 0
        /// Input events: each touch or key that goes down, moves or comes up
        /// on iOS, each action request on Android.
        public var inputEvents = 0
        /// Deliveries of input. One delivery can carry many events.
        public var inputSends = 0
        /// The fixed pauses that the code asked for, not how long they took.
        public var waitMs = 0.0
        /// Pauses between two checks of a condition. Their number, and the
        /// reads that belong to them, depend on the speed of the machine.
        public var polls = 0

        public init() {}
    }

    /// Why the wait for the screen after an action ended.
    public enum SettleEnd: String, Codable, Sendable {
        /// The screen came to rest.
        case settled
        /// It was still changing at the time limit.
        case limit
        /// A read failed.
        case failed
    }

    /// `action` is the command itself, `settle` the wait for the screen after
    /// it. The second one polls, so it is for information only.
    public struct Report: Codable, Equatable, Sendable {
        public var action = Counts()
        public var settle: Counts?
        public var settleEnd: SettleEnd?

        public init() {}
    }

    @TaskLocal public static var current: OperationStats?
    @TaskLocal private static var settling = false

    private let lock = NSLock()
    private var state = Report()

    public init() {}

    public var report: Report { lock.withLock { state } }

    /// True when the caller of the command asked for the counts.
    public static func isRequested(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["SIM_USE_STATS"] == "1"
    }

    /// Changes the counts of the running command, if somebody counts.
    public static func count(_ change: (inout Counts) -> Void) {
        guard let stats = current else { return }
        let settling = Self.settling
        stats.lock.withLock {
            if settling {
                var counts = stats.state.settle ?? Counts()
                change(&counts)
                stats.state.settle = counts
            } else {
                change(&stats.state.action)
            }
        }
    }

    /// Counts everything in `watch` as the wait for the screen.
    static func settle<Result>(
        end: (Result) -> SettleEnd, _ watch: () async -> Result
    ) async -> Result {
        guard let stats = current else { return await watch() }
        let result = await $settling.withValue(true) { await watch() }
        stats.lock.withLock {
            stats.state.settle = stats.state.settle ?? Counts()
            stats.state.settleEnd = end(result)
        }
        return result
    }
}

/// The pauses of a command. Use these and not `Task.sleep` or `Thread.sleep`,
/// so that `OperationStats` knows about them (`OperationStatsTests` checks that).
public enum HostWait {
    /// A pause of a fixed length.
    public static func pause(for duration: Duration) async throws {
        OperationStats.count { $0.waitMs += duration.milliseconds }
        try await Task.sleep(for: duration)
    }

    /// The pause between two checks of a condition.
    public static func poll(for duration: Duration) async throws {
        OperationStats.count { $0.polls += 1 }
        try await Task.sleep(for: duration)
    }

    /// `pause` for code that is not async.
    public static func block(seconds: TimeInterval) {
        OperationStats.count { $0.waitMs += seconds * 1000 }
        Thread.sleep(forTimeInterval: seconds)
    }

    /// `poll` for code that is not async.
    public static func blockingPoll(seconds: TimeInterval) {
        OperationStats.count { $0.polls += 1 }
        Thread.sleep(forTimeInterval: seconds)
    }
}

private extension Duration {
    var milliseconds: Double {
        Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}
