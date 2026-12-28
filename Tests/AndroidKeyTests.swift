// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

@Suite("Android Keyboard Events", .serialized, .enabled(if: isAndroidE2EEnabled))
struct AndroidKeyTests {
    @Test("HID A, a sequence and Backspace edit a focused field")
    func edit() async throws {
        try await AndroidE2E.launch(screen: "text-input")
        try await AndroidE2E.run("tap '#focus_button'")
        try await AndroidE2E.run("key 4")
        try await AndroidE2E.run("key-sequence --keycodes 5,6 --delay 0")
        try await expectText("abc")
        try await AndroidE2E.run("android key 42")
        try await expectText("ab")

        let refusal = try await AndroidE2E.run("key-sequence --keycodes 7,50", allowFailure: true)
        #expect(refusal.exitCode != 0)
        #expect(refusal.output.contains("HID 50"))
        try await expectText("ab")
    }

    @Test("Ctrl+A selects all on Android 13 or later and is refused on older devices")
    func selectAll() async throws {
        try await AndroidE2E.launch(screen: "text-input")
        try await AndroidE2E.run("tap '#focus_button'")
        try await AndroidE2E.run("android key-sequence --keycodes 4,5")
        try await expectText("ab")

        let adb = try AndroidE2E.adbPath()
        let serial = try AndroidE2E.requireSerial()
        let sdk = try await CommandRunner.run("\(adb) -s \(serial) shell getprop ro.build.version.sdk")
        let api = try #require(Int(sdk.output.trimmingCharacters(in: .whitespacesAndNewlines)))
        let result = try await AndroidE2E.run("key-combo --modifiers 224 --key 4", allowFailure: true)
        if api < 33 {
            #expect(result.exitCode != 0)
            #expect(result.output.contains("Android 13"))
            try await expectText("ab")
        } else {
            try #require(result.exitCode == 0)
            try await AndroidE2E.run("key 6")
            try await expectText("c")
        }
    }

    private func expectText(_ expected: String) async throws {
        let ui = try await AndroidE2E.waitForOutline(timeout: 15) {
            AndroidE2E.trailingValue($0.label(resourceId: "text_echo")) == expected
        }
        #expect(AndroidE2E.trailingValue(ui.label(resourceId: "text_echo")) == expected)
    }
}
