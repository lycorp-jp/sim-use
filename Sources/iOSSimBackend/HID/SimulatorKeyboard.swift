// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import FBControlCore
import FBSimulatorControl
import SimUseCore

package enum SimulatorKeyboard {
    static func validate(_ action: HIDKeyAction) throws {
        switch action {
        case .key(_, let duration?) where duration > 10:
            throw ValidationError("Duration must not exceed 10 seconds.")
        case .combo(let modifiers, _) where modifiers.count > 8:
            throw ValidationError("At most 8 modifier keycodes may be provided.")
        case .sequence(_, let delay) where delay > 5:
            throw ValidationError("Delay must not exceed 5 seconds.")
        case .sequence(let keys, _) where keys.count > 100:
            throw ValidationError("Key sequence must not exceed 100 keys.")
        default: break
        }
    }

    static func event(_ action: HIDKeyAction) -> SimulatorHIDEvent {
        switch action {
        case .key(let key, nil):
            return .shortKeyPress(UInt32(key))
        case .key(let key, let duration?):
            return .composite([
                .keyboard(direction: .down, keyCode: UInt32(key)),
                .delay(duration),
                .keyboard(direction: .up, keyCode: UInt32(key))
            ])
        case let .sequence(keys, delay):
            var events: [SimulatorHIDEvent] = []
            for (index, key) in keys.enumerated() {
                if index > 0 && delay > 0 { events.append(.delay(delay)) }
                events.append(.shortKeyPress(UInt32(key)))
            }
            return .composite(events)
        case let .combo(modifiers, key):
            var events = modifiers.map { SimulatorHIDEvent.keyboard(direction: .down, keyCode: UInt32($0)) }
            events.append(.shortKeyPress(UInt32(key)))
            for modifier in modifiers.reversed() {
                events.append(.keyboard(direction: .up, keyCode: UInt32(modifier)))
            }
            return .composite(events)
        }
    }

    package static func perform(_ action: HIDKeyAction, udid: String) async throws {
        do { try validate(action) }
        catch let error as ValidationError { throw CLIError(errorDescription: error.message) }
        let logger = SimUseLogger()
        try await performEssentialSetup(logger: logger)
        try await performGlobalSetup(logger: logger)
        if case .combo = action {
            let session = try await HIDInteractor.makeSession(for: udid, logger: logger)
            try await HIDInteractor.connectHardwareKeyboardIfSoftwareKeyboardShown(in: session, logger: logger)
            try await HIDInteractor.performHIDEvent(event(action), in: session, logger: logger)
        } else {
            try await HIDInteractor.performHIDEvent(event(action), for: udid, logger: logger)
        }
    }
}
