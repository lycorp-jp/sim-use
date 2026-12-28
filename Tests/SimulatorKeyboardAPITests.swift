// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import iOSSimBackend
import Testing

@Suite("Public simulator keyboard API")
struct SimulatorKeyboardAPITests {
    @Test func singleKey() throws {
        var command = try IOSSimKeyCommand.parse(["40", "--duration", "0.5"])
        #expect(command.keycode == 40)
        #expect(command.duration == 0.5)
        command.keycode = 42
        command.duration = nil
        try IOSSimKeyCommand.validateOptions(keycode: command.keycode, duration: command.duration)
        command.duration = 11
        #expect(throws: ValidationError.self) { try command.validate() }
    }

    @Test func combination() throws {
        var command = try IOSSimKeyComboCommand.parse(["--modifiers", "227", "--key", "4"])
        #expect(command.modifiersString == "227")
        #expect(command.key == 4)
        command.modifiersString = "224,225"
        command.key = 5
        try IOSSimKeyComboCommand.validateOptions(modifiersString: command.modifiersString, key: command.key)
        #expect(throws: ValidationError.self) {
            try IOSSimKeyComboCommand.validateOptions(modifiersString: "224,,225", key: 5)
        }
    }

    @Test func sequence() throws {
        var command = try IOSSimKeySequenceCommand.parse(["--keycodes", "4,5", "--delay", "0.2"])
        #expect(command.keycodesString == "4,5")
        #expect(command.delay == 0.2)
        command.keycodesString = "6,7"
        command.delay = nil
        try IOSSimKeySequenceCommand.validateOptions(keycodesString: command.keycodesString, delay: command.delay)
        #expect(throws: ValidationError.self) {
            try IOSSimKeySequenceCommand.validateOptions(keycodesString: "4,5", delay: 6)
        }
    }
}
