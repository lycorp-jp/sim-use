// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import SimUseCore

/// Keys by their HID usage, which a physical device takes without a translation.
/// Work record: docs/ai/074-keyboard-commands/002-physical-ios.md
package enum PhysicalKeyboard {
    /// In milliseconds: the time that a key is held, and the shortest pause between two.
    private static let hold = 50
    private static let sequenceHold = 20
    private static let limit = Int(IOSDeviceInput.maximumDuration * 1000)

    package static func send(_ action: HIDKeyAction, udid: String) async throws -> CommandAdvisory? {
        try await send(action) { try await IOSDeviceInput.send(.keyboard($0), udid: udid) }
    }

    static func send(
        _ action: HIDKeyAction, part send: (DeviceKeyboard) async throws -> CommandAdvisory?
    ) async throws -> CommandAdvisory? {
        let parts = try parts(action)
        var advisories: [CommandAdvisory] = []
        var sent = 0
        for (index, part) in parts.enumerated() {
            do {
                if index > 0, case .sequence(_, let delay) = action { try await HostWait.pause(for: .seconds(delay)) }
                if let advisory = try await send(part), !advisories.contains(advisory) { advisories.append(advisory) }
            } catch where index > 0 {
                // Also a refusal: it is only one of this part.
                throw CodedFailure(
                    code: "outcome_unknown",
                    errorDescription: "Stopped at part \(index + 1) of \(parts.count), after \(sent) of \(action.count) keys. The keys of this part were possibly sent. \(error.localizedDescription)",
                    hint: "Look at the screen before you continue. Do not send the sequence again.")
            }
            sent += part.count
        }
        return CommandAdvisory.merged(advisories)
    }

    /// Checks all keys, so that nothing is sent when one of them is refused.
    static func parts(_ action: HIDKeyAction) throws -> [DeviceKeyboard] {
        switch action {
        case .key(let key, let duration):
            // `Int` traps on a value that is too large for it, so compare first.
            let time = duration.map { max(1, ($0 * 1000).rounded(.up)) } ?? Double(hold)
            guard time < Double(limit) else {
                throw refusal(
                    "key --duration \(duration ?? 0)", "one input there must be shorter than \(limit / 1000) seconds",
                    "Use a shorter --duration.")
            }
            return [.press(try usages([key], verb: "key"), modifiers: [], hold: Int(time), gap: 0)]

        case .combo(let modifiers, let key):
            let verb = "key-combo"
            guard Set(modifiers + [key]).count == modifiers.count + 1, modifiers.allSatisfy((224...231).contains) else {
                throw refusal(verb, "it takes the modifiers 224-231, each one time, and another key", "Correct --modifiers and --key.")
            }
            return [.press(try usages([key], verb: verb), modifiers: try usages(modifiers, verb: verb), hold: hold, gap: 0)]

        case .sequence(let keys, let delay):
            let verb = "key-sequence"
            guard keys.count <= 100, delay <= 5 else {
                throw refusal(verb, "a sequence has at most 100 keys and a delay of at most 5 seconds", "Send fewer keys, or use a shorter --delay.")
            }
            let usages = try usages(keys, verb: verb)
            let gap = max(sequenceHold, Int((delay * 1000).rounded()))
            let size = min(DeviceKeyboard.pressCapacity, (limit - 1 + gap) / (sequenceHold + gap))
            return stride(from: 0, to: usages.count, by: size).map {
                .press(Array(usages[$0..<min($0 + size, usages.count)]), modifiers: [], hold: sequenceHold, gap: gap)
            }
        }
    }

    private static func usages(_ keys: [Int], verb: String) throws -> [UInt32] {
        try keys.enumerated().map { index, key in
            guard DeviceKeyboard.supports(key) else {
                throw refusal(verb, "HID \(key) at position \(index + 1) is not a key there", "Use 4-164, 176-221 or 224-231.")
            }
            return UInt32(key)
        }
    }

    private static func refusal(_ verb: String, _ reason: String, _ alternative: String) -> TargetCapabilityError {
        .physicalIOS(verb: verb, reason: "\(reason). No keys were sent.", alternative: alternative)
    }
}

private extension HIDKeyAction {
    var count: Int { if case .sequence(let keys, _) = self { keys.count } else { 1 } }
}

private extension DeviceKeyboard {
    var count: Int { if case .press(let keys, _, _, _) = self { keys.count } else { 0 } }
}
