// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// The Android input shell accepts Android KeyEvent constants, never HID usages.
/// Keep the mapping explicit. For example, passing HID A (4) through would press Back.
package enum AndroidKeyboard {
    package static func send(_ action: HIDKeyAction, serial: String) async throws {
        let adb = Adb()
        try await send(action) { try adb.shell(serial: serial, args: $0) }
    }

    private static func keyCode(_ hid: Int, position: Int) throws -> Int {
        switch hid {
        case 4...29: return hid + 25    // A...Z
        case 30...38: return hid - 22   // 1...9
        case 39: return 7              // 0
        // Enter, Escape, Backspace, Tab, Space, Minus, Equals, brackets, Backslash
        case 40...49: return [66, 111, 67, 61, 62, 69, 70, 71, 72, 73][hid - 40]
        // Semicolon, Quote, Grave, Comma, Period, Slash, Caps Lock
        case 51...57: return [74, 75, 68, 55, 56, 76, 115][hid - 51]
        case 58...69: return hid + 73  // F1...F12
        // Print Screen, Scroll Lock, Pause, Insert, Home, Page Up, Delete, End, Page Down
        case 70...78: return [120, 116, 121, 124, 122, 92, 112, 123, 93][hid - 70]
        case 79...82: return [22, 21, 20, 19][hid - 79] // Right, Left, Down, Up
        // Num Lock, keypad Divide, Multiply, Subtract, Add, Enter
        case 83...88: return [143, 154, 155, 156, 157, 160][hid - 83]
        case 89...97: return hid + 56  // Keypad 1...9
        case 98: return 144
        case 99: return 158
        case 103: return 161
        case 224...231: return [113, 59, 57, 117, 114, 60, 58, 118][hid - 224]
        default:
            throw CLIError(errorDescription: "Android has no supported mapping for HID \(hid) at position \(position). Use type for text or button for navigation.")
        }
    }

    static func send(_ action: HIDKeyAction, shell: ([String]) throws -> Adb.RunResult) async throws {
        func requireSDK(_ minimum: Int, version: Int, verb: String) throws {
            let sdk = try? shell(["getprop", "ro.build.version.sdk"]).stdout
            guard let sdk, let level = Int(sdk.trimmingCharacters(in: .whitespacesAndNewlines)), level >= minimum else {
                throw CLIError(errorDescription: "\(verb) requires Android \(version) or later (API \(minimum)+). Check the device version. No keys were sent.")
            }
        }

        func inject(_ args: [String], completed: Int = 0, total: Int = 1) throws {
            do {
                let result = try shell(["input"] + args)
                // Some input versions print usage and an error but exit zero.
                let output = (result.stdout + "\n" + result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
                if !output.isEmpty {
                    throw CLIError(errorDescription: String(output.suffix(512)))
                }
            } catch {
                throw CodedFailure(
                    code: "outcome_unknown",
                    errorDescription: "adb completed \(completed) of \(total) key operations. The last request may have reached the device. \(error.localizedDescription)",
                    hint: "Check the current UI before continuing. Do not replay the input."
                )
            }
        }

        switch action {
        case let .key(hid, duration):
            let code = try keyCode(hid, position: 1)
            var args = ["keyevent"]
            if let duration {
                guard (0.001...10).contains(duration) else {
                    throw CLIError(errorDescription: "On Android, use --duration between 0.001 and 10 seconds.")
                }
                try requireSDK(35, version: 15, verb: "key --duration")
                args += ["--duration", String(Int((duration * 1000).rounded()))]
            }
            try inject(args + [String(code)])

        case let .combo(modifiers, key):
            var seen = Set<Int>()
            for (index, hid) in modifiers.enumerated() {
                guard (224...231).contains(hid), seen.insert(hid).inserted, hid != key else {
                    throw CLIError(errorDescription: "Invalid modifier HID \(hid) at position \(index + 1). Use distinct modifiers 224-231 and a separate target key.")
                }
            }
            let codes = try (modifiers + [key]).enumerated().map { try String(keyCode($0.element, position: $0.offset + 1)) }
            try requireSDK(33, version: 13, verb: "key-combo")
            try inject(["keycombination"] + codes)

        case let .sequence(keys, delay):
            guard keys.count <= 100, (0...5).contains(delay) else {
                throw CLIError(errorDescription: "Use at most 100 keys and a delay of 0 to 5 seconds on Android.")
            }
            let codes = try keys.enumerated().map { try String(keyCode($0.element, position: $0.offset + 1)) }
            if delay == 0 {
                try inject(["keyevent"] + codes, total: codes.count)
                return
            }
            for (index, code) in codes.enumerated() {
                if index > 0 {
                    do {
                        try await HostWait.pause(for: .seconds(delay))
                    } catch {
                        throw CodedFailure(
                            code: "outcome_unknown",
                            errorDescription: "Sequence interrupted after adb completed \(index) of \(codes.count) keys.",
                            hint: "Check the current UI before continuing. Do not replay the input."
                        )
                    }
                }
                try inject(["keyevent", code], completed: index, total: codes.count)
            }
        }
    }
}
