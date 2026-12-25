// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation

/// When a read of an iOS simulator also reads the deeper tree that an app
/// gives only to a test client.
public enum DeepReadMode: String, Codable, Sendable, CaseIterable, ExpressibleByArgument {
    /// Only when the normal tree shows a sign that the deeper one has more.
    case auto
    case on
    case off
}

/// What one read did about the deeper tree.
public struct DeepReadReport: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case notRead = "not_read"
        case read
        /// The screen changed during the read, so nothing was added.
        case screenChanged = "screen_changed"
        /// The deeper tree could not be read. The result is the normal one.
        case failed
    }

    public let mode: DeepReadMode
    /// The signs in the normal tree, also when `mode` does not use them.
    public let signals: [String]
    public var outcome: Outcome
    /// The elements that a hit-test found on the screen and that were added.
    /// The normal read can find some of them with its own hit-tests, so this
    /// is not how many more elements the result has.
    public var confirmed: Int

    public init(mode: DeepReadMode, signals: [String], outcome: Outcome = .notRead, confirmed: Int = 0) {
        self.mode = mode
        self.signals = signals
        self.outcome = outcome
        self.confirmed = confirmed
    }

    /// Whether a read with `wanted` can have more elements than this one. After
    /// a deep read that failed, another one would most likely fail too.
    public func isPartial(for wanted: DeepReadMode) -> Bool {
        switch outcome {
        case .read, .failed: return false
        case .screenChanged: return true
        case .notRead: return mode == .off && (wanted == .on || wanted == .auto && !signals.isEmpty)
        }
    }

    /// The line below the header of the outline. Nil when the read was a normal one.
    public var line: String? {
        let reason = mode == .on ? "on" : signals.joined(separator: ", ")
        switch outcome {
        case .notRead: return nil
        case .read: return "Deep read: \(reason); \(confirmed) \(confirmed == 1 ? "element" : "elements") confirmed"
        case .screenChanged:
            return "Deep read: \(reason); nothing added, the screen changed during the read. "
                + "After the transition, run `sim-use ui --device <UDID>` and use the new numbers."
        case .failed: return "Deep read: \(reason); failed, this is the normal read"
        }
    }
}
