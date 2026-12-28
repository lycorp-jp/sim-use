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
    /// Each key in turn, all with the same modifiers held. Times in milliseconds.
    case press([UInt32], modifiers: [UInt32], hold: Int, gap: Int)

    // Seven events for the two guard presses, four for each stroke.
    package static let capacity = (256 - 7) / 4
    /// Down, delay, up and the gap to the next key.
    package static let pressCapacity = 256 / 4

    /// The usages of the keyboard page that idb takes.
    package static func supports(_ usage: Int) -> Bool {
        (0x04...0xA4).contains(usage) || (0xB0...0xDD).contains(usage) || (0xE0...0xE7).contains(usage)
    }

    package var events: [Event] {
        switch self {
        case .paste:
            return [.down(227), .delay(100), .down(25), .delay(50), .up(25), .delay(50), .up(227)]
        case .press(let keys, let modifiers, let hold, let gap):
            var result: [Event] = modifiers.map { .down($0) }
            if !modifiers.isEmpty { result.append(.delay(100)) }
            for (index, key) in keys.enumerated() {
                if index > 0 { result.append(.delay(gap)) }
                result += [.down(key), .delay(hold), .up(key)]
            }
            if !modifiers.isEmpty { result.append(.delay(50)) }
            return result + modifiers.reversed().map { .up($0) }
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
