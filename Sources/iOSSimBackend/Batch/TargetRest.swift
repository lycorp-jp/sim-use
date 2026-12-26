// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Waits until a target stays at one place before a batch step taps it.
///
/// Right after an earlier step sent input, the screen can be between two
/// pages. The tree then already lists the target, often at its final place,
/// but the control of the old page still takes the touch, or the app takes
/// no touch at all. The tap would report success in both cases.
///
/// Only the target counts, not the rest of the screen: an animation or a
/// timer somewhere else must not hold up the batch.
enum TargetRest {
    /// How long a target may keep moving, unless `--wait-timeout` is longer.
    static let defaultLimit: TimeInterval = 3

    struct NotAtRest: LocalizedError {
        let limit: TimeInterval

        var errorDescription: String? {
            "The target kept moving for \(limit.formatted()) s, so it was not tapped. "
                + "Set `--wait-timeout` above \(limit.formatted()) to wait longer, or send the steps as separate commands."
        }
    }

    /// `first` is a target that was just read, or nil with the reason in
    /// `missing`. Returns the target of the
    /// first two reads in a row, at least `quiet` apart, that have it at the
    /// same place. A read that does not find the target counts as a move.
    /// No read starts after `limit`. One that started before it still counts:
    /// a slow read must not turn a target at rest into a failure.
    @MainActor
    static func wait<Target>(
        for first: Target?,
        missing: ElementResolutionError? = nil,
        quiet: TimeInterval,
        limit: TimeInterval,
        place: (Target) -> (x: Double, y: Double),
        now: () -> TimeInterval,
        sleep: (TimeInterval) async throws -> Void,
        read: () async throws -> Target
    ) async throws -> Target {
        let start = now()
        var last = first
        var missing = missing
        while now() - start + quiet <= limit {
            try await sleep(quiet)
            // A sleep can end late.
            guard now() - start <= limit else { break }
            do {
                let current = try await read()
                if let last, isSamePlace(place(last), place(current)) { return current }
                (last, missing) = (current, nil)
            } catch let error as ElementResolutionError where error.isRetryableDuringWait {
                (last, missing) = (nil, error)
            }
        }
        throw missing ?? NotAtRest(limit: limit)
    }

    private static func isSamePlace(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Bool {
        abs(a.x - b.x) < 1 && abs(a.y - b.y) < 1
    }
}
