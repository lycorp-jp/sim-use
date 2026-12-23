// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import FBSimulatorControl
import Foundation
import Testing

// `type` sends one composite per character, so the per-send stabilization
// delay is paid once per character and not once per key event, and a
// character's Shift travels with its key. No simulator needed.
@Suite("Type keystrokes")
struct TypeKeystrokeTests {
    private func size(_ event: FBSimulatorHIDEvent) -> Int {
        if case .composite(let events) = event { return events.count }
        return 1
    }

    @Test("One send per character; a shifted character carries its Shift")
    func helloWorld() throws {
        let keystrokes = try TextToHIDEvents.keystrokes(for: "Hello World")
        // Plain key: down, up. Shifted key: Shift down, key down, key up, Shift up.
        #expect(keystrokes.map(size) == [4, 2, 2, 2, 2, 2, 4, 2, 2, 2, 2])
    }

    @Test("The keystrokes hold the same key events, in the same order, as the flat conversion")
    func sameEvents() throws {
        let text = "Hello World@1\n"
        let flat = try TextToHIDEvents.convertTextToHIDEvents(text)
        let grouped = try TextToHIDEvents.keystrokes(for: text)
        #expect(grouped.map(size).reduce(0, +) == flat.count)
        #expect(String(describing: FBSimulatorHIDEvent.composite(flat))
            == String(describing: FBSimulatorHIDEvent.composite(grouped.flatMap { event -> [FBSimulatorHIDEvent] in
                if case .composite(let events) = event { return events }
                return [event]
            })))
    }

    @Test("Empty text, no sends; an unsupported character throws")
    func edges() throws {
        #expect(try TextToHIDEvents.keystrokes(for: "").isEmpty)
        #expect(throws: (any Error).self) { try TextToHIDEvents.keystrokes(for: "猫") }
    }

    @Test("A composite holding a key event counts as keyboard input")
    func containsKeyboard() {
        let keys: [FBSimulatorHIDEvent] = [.keyboard(direction: .down, keyCode: 4), .keyboard(direction: .up, keyCode: 4)]
        #expect(FBSimulatorHIDEvent.composite(keys).containsKeyboard)
        #expect(!FBSimulatorHIDEvent.delay(0.1).containsKeyboard)
    }
}
