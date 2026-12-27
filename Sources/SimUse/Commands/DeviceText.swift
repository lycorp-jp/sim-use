// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import iOSDeviceBackend
import iOSSimBackend
import SimUseCore

enum DeviceText {
    static func keyboard(_ text: String) throws -> DeviceKeyboard {
        guard !text.isEmpty else { throw CLIError(errorDescription: "No text to type. Nothing was sent.") }
        var keys = [DeviceKeyboard.Key]()
        var remaining = DeviceKeyboard.capacity
        for character in text {
            let key = KeyEvent.keyCodeForString(String(character))
            guard let byte = character.asciiValue, (32...126).contains(byte), key.keyCode != 0 else {
                throw CLIError(errorDescription: "Only printable US ASCII can be typed. Nothing was sent. Use `paste` for other text.")
            }
            remaining -= key.shift ? 2 : 1
            guard remaining >= 0 else {
                throw CLIError(errorDescription: "Type at most \(DeviceKeyboard.capacity) characters. Each character that needs Shift counts twice. Nothing was sent. Use `paste` for longer text.")
            }
            keys.append(.init(usage: UInt32(key.keyCode), shift: key.shift))
        }
        return .type(keys)
    }
}
