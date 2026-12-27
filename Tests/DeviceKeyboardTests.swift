// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
import DeviceInputProtocol
import Foundation
import Testing

@Suite("Physical keyboard sequences")
struct DeviceKeyboardTests {
    @Test("One recipe holds the entire input and releases all keys")
    func sequence() throws {
        let keys = try DeviceText.keyboard("a!")
        #expect(keys.events == [
            .down(225), .delay(100), .up(225), .delay(50),
            .down(4), .delay(20), .up(4), .delay(20),
            .down(225), .delay(20), .down(30), .delay(20), .up(30), .delay(20), .up(225), .delay(20),
            .down(225), .delay(100), .up(225),
        ])
        #expect(DeviceKeyboard.paste.events == [
            .down(227), .delay(100), .down(25), .delay(50), .up(25), .delay(50), .up(227),
        ])
    }

    @Test("A shifted character uses two of 62 places")
    func limits() throws {
        for text in [String(repeating: "x", count: 62), String(repeating: "A", count: 31), String(repeating: "Ab", count: 20) + "?"] {
            #expect(try DeviceText.keyboard(String(text)).events.count == 255)
            #expect(throws: (any Error).self) { try DeviceText.keyboard(String(text) + "x") }
        }
        for byte in UInt8(32)...126 { _ = try DeviceText.keyboard(String(Unicode.Scalar(byte))) }
    }

    @Test("Invalid input never types a prefix", arguments: ["", "a\n", "a\t", "a\0", "aé", "a💬", "a\u{7f}"])
    func invalid(_ text: String) {
        #expect(throws: (any Error).self) { try DeviceText.keyboard(text) }
    }
}
