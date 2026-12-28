// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation

/// USB keyboard page (0x07) usages and times in seconds, before platform translation.
package enum HIDKeyAction: Equatable, Sendable {
    case key(Int, duration: Double?)
    case combo(modifiers: [Int], key: Int)
    case sequence([Int], delay: Double)
}

package protocol HIDKeyOptions: ParsableArguments {
    static var verb: String { get }
    static var summary: String { get }
    var action: HIDKeyAction { get throws }
}

package struct KeyOptions: HIDKeyOptions {
    package static let verb = "key"
    package static let summary = "Press a USB HID keyboard key. Home (74) moves the caret. Use button home for the Home screen."

    @Argument(help: "USB HID keycode (0-255), e.g. 4 for A, 40 for Enter or 42 for Backspace.")
    package var keycode: Int

    @Option(help: "Hold the key for this many seconds. Timed holds on Android require Android 15 or later. On a physical iOS device it must be shorter than 5.")
    package var duration: Double?

    package init() {}

    package var action: HIDKeyAction {
        get throws { try Self.makeAction(keycode: keycode, duration: duration) }
    }

    package static func makeAction(keycode: Int, duration: Double?) throws -> HIDKeyAction {
        guard (0...255).contains(keycode) else { throw ValidationError("Keycode must be between 0 and 255.") }
        if let duration, !duration.isFinite || duration <= 0 {
            throw ValidationError("Duration must be greater than 0 and finite.")
        }
        return .key(keycode, duration: duration)
    }
}

package struct KeyComboOptions: HIDKeyOptions {
    package static let verb = "key-combo"
    package static let summary = "Press a USB HID key with modifiers. Android 13+ maps Command to Meta. Use Ctrl (224) for Ctrl+A."

    @Option(name: .customLong("modifiers"), help: "Comma-separated HID modifiers. Left Ctrl, Shift, Alt, Command are 224-227. Right keys are 228-231.")
    package var modifiersString: String

    @Option(help: "HID keycode to press while the modifiers are held (0-255).")
    package var key: Int

    package init() {}

    package var action: HIDKeyAction {
        get throws { try Self.makeAction(modifiersString: modifiersString, key: key) }
    }

    package static func makeAction(modifiersString: String, key: Int) throws -> HIDKeyAction {
        let modifiers = try parseKeycodes(modifiersString, fieldName: "modifier keycodes")
        guard (0...255).contains(key) else { throw ValidationError("Key must be between 0 and 255.") }
        return .combo(modifiers: modifiers, key: key)
    }
}

package struct KeySequenceOptions: HIDKeyOptions {
    package static let verb = "key-sequence"
    package static let summary = "Press and release USB HID keys in order."

    @Option(name: .customLong("keycodes"), help: "Comma-separated HID keycodes, e.g. 4,5,6 for A, B, C.")
    package var keycodesString: String

    @Option(help: "Delay between key presses in seconds (default: 0.1). On a physical iOS device a long sequence is sent in parts, with a longer delay between two parts.")
    package var delay: Double?

    package init() {}

    package var action: HIDKeyAction {
        get throws { try Self.makeAction(keycodesString: keycodesString, delay: delay) }
    }

    package static func makeAction(keycodesString: String, delay: Double?) throws -> HIDKeyAction {
        let codes = try parseKeycodes(keycodesString, fieldName: "keycodes")
        let seconds = delay ?? 0.1
        guard seconds.isFinite, seconds >= 0 else { throw ValidationError("Delay must be non-negative and finite.") }
        return .sequence(codes, delay: seconds)
    }
}

private func parseKeycodes(_ value: String, fieldName: String) throws -> [Int] {
    let tokens = value.split(separator: ",", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
    let invalid = tokens.filter { Int($0) == nil }
    guard invalid.isEmpty else {
        throw ValidationError("All \(fieldName) must be valid integers. Invalid token(s): \(invalid.joined(separator: ", "))")
    }
    let codes = tokens.compactMap(Int.init)
    if let invalid = codes.enumerated().first(where: { !(0...255).contains($0.element) }) {
        throw ValidationError("All \(fieldName) must be between 0 and 255. Invalid keycode: \(invalid.element) at position \(invalid.offset + 1).")
    }
    return codes
}
