// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A lock screen seen by Android. A successful read after input replaces
/// the pre-dispatch report, even if that read shows the app again.
public enum KeyguardNotice: String, Codable, Sendable {
    case screen
    case beforeInput = "before_input"

    var line: String {
        switch self {
        case .screen: "[i] Android lock screen detected."
        case .beforeInput: "[i] Android lock screen detected before input."
        }
    }
}

/// Scope the observation to one command, not a shared bridge session.
package final class CommandKeyguard: @unchecked Sendable {
    @TaskLocal package static var current: CommandKeyguard?
    private let lock = NSLock()
    private var latest: KeyguardNotice?

    var notice: KeyguardNotice? { lock.withLock { latest } }

    package func read(_ locked: Bool) {
        lock.withLock { latest = locked ? .screen : nil }
    }

    package func input(_ locked: Bool) {
        lock.withLock { latest = locked ? .beforeInput : nil }
    }
}
