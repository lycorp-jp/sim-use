// SPDX-License-Identifier: Apache-2.0
import Foundation

/// An Android serial on an explicit simulator command is a target mismatch.
public enum HIDKeyCommandHelp {
    public static func androidUnsupportedMessage(verb: String, udid: String) -> String {
        let command = verb.hasPrefix("ios ") ? String(verb.dropFirst(4)) : verb
        guard ["key", "key-combo", "key-sequence"].contains(command) else {
            return "`\(verb)` is not supported on Android (\(udid)). Pass the UDID of an iOS Simulator."
        }
        return """
        `\(verb)` targets an iOS Simulator. For Android device \(udid), use \
        `sim-use \(command)` with the same USB HID arguments and --device \(udid). \
        Use sim-use type for text or sim-use button for navigation.
        """
    }
}
