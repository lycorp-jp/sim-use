// SPDX-License-Identifier: Apache-2.0

/// A single recipe. A key that needs Shift costs two strokes.
/// Work record: docs/ai/067-device-input-helper/004-keyboard.md
public enum DeviceKeyboard: Codable, Equatable, Sendable {
    public struct Key: Codable, Equatable, Sendable {
        package let usage: UInt32
        package let shift: Bool

        package init(usage: UInt32, shift: Bool) {
            (self.usage, self.shift) = (usage, shift)
        }
    }

    package enum Event: Equatable, Sendable {
        case down(UInt32), up(UInt32), delay(Int) // milliseconds
    }

    case type([Key])
    case paste

    // Seven events for the two guard presses, four for each stroke.
    package static let capacity = (256 - 7) / 4

    package var events: [Event] {
        switch self {
        case .paste:
            return [.down(227), .delay(100), .down(25), .delay(50), .up(25), .delay(50), .up(227)]
        case .type(let keys):
            // Shift alone gives the keyboard time to start and keeps the last
            // character away from the end of the sequence, where it can be lost.
            let shift: UInt32 = 225
            var result: [Event] = [.down(shift), .delay(100), .up(shift), .delay(50)]
            for key in keys {
                if key.shift { result += [.down(shift), .delay(20)] }
                result += [.down(key.usage), .delay(20), .up(key.usage), .delay(20)]
                if key.shift { result += [.up(shift), .delay(20)] }
            }
            return result + [.down(shift), .delay(100), .up(shift)]
        }
    }
}
