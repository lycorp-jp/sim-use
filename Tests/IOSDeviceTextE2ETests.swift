// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

@Suite("Physical device text", .serialized, .enabled(if: isDeviceE2EEnabled))
struct IOSDeviceTextE2ETests {
    typealias E2E = IOSDeviceE2E

    private func open(_ expected: String, secure: Bool = false, placeholder: String = "", initial: String = "", hidden: Bool = false) async throws {
        try await E2E.open("\(try E2E.variable("SIM_USE_E2E_DEVICE_BUNDLE")) --launch-arg screen=device-text", environment: [
            "DEVICE_TEXT_EXPECTED": expected, "DEVICE_TEXT_SECURE": secure ? "1" : "0",
            "DEVICE_TEXT_PLACEHOLDER": placeholder, "DEVICE_TEXT_INITIAL": initial, "DEVICE_TEXT_HIDDEN": hidden ? "1" : "0",
        ])
        if hidden {
            // `ui` does not list this field, so it does not show its focus.
            try await E2E.waitUntil("the keyboard is open") { try await E2E.run("keyboard-state").contains("soft") }
            return
        }
        try await E2E.waitUntil("the field is editing") {
            try await E2E.run("ui").split(separator: "\n").contains { $0.contains("#device-text-field") && $0.contains("focused") }
        }
    }

    private func matches() async throws -> Bool {
        struct Record: Decodable { let matches: Bool }
        return try await E2E.lines(Record.self, "text.jsonl").last?.matches == true
    }

    @Test("The app receives all keys, including Shift and the second sequence", arguments: ["Hello123!", String(repeating: "ab9", count: 23)])
    func type(text: String) async throws {
        try await open(text)
        let start = Date()
        let result = try await E2E.run("type '\(text)' --json")
        print("type: \(text.count) characters in \(Date().timeIntervalSince(start)) s")
        #expect(result.contains("matched"))
        #expect(!result.contains(text))
        #expect(try await matches())
    }

    @Test("A placeholder is not text, and existing text stays", arguments: ["", "old "], [false, true])
    func placeholder(initial: String, hidden: Bool) async throws {
        try await open("\(initial)abcdef", placeholder: "Search", initial: initial, hidden: hidden)
        #expect(try await E2E.run("type abc --json").contains("matched"))
        #expect(try await E2E.run("type def --json").contains("matched"))
        #expect(try await matches())
        // A field without a label has its text in the place of the label.
        #expect(try await E2E.run("ui").contains(#"\#(hidden ? "value=" : "")"\#(initial)abcdef""#))
    }

    @Test("The clear button in a search bar gets the tap by its number")
    func clearButton() async throws {
        try await open("", initial: "abc", hidden: true)
        #expect(try await !matches())
        let line = try #require(try await E2E.run("ui").split(separator: "\n").first { $0.contains(#"Button  "Clear""#) })
        #expect(try await E2E.run("tap '\(try #require(line.split(separator: " ").first))' --json").contains("outer_control_at_point"))
        #expect(try await matches())
    }

    @Test("--no-wait skips verification but the app still receives the input")
    func noWait() async throws {
        try await open("Hello123!")
        let start = Date()
        let result = try await E2E.run("type 'Hello123!' --no-wait --json")
        print("type --no-wait: 9 characters in \(Date().timeIntervalSince(start)) s")
        #expect(result.contains("skipped"))
        try await E2E.waitUntil("the input arrives") { try await matches() }
    }

    @Test("The app can confirm the secure input but the command cannot")
    func secure() async throws {
        try await open("Sample9", secure: true, placeholder: "Password")
        let result = try await E2E.run("type Sample9")
        #expect(result.contains("not verified") && !result.contains("Sample9"))
        #expect(try await matches())
    }

    @Test("Keyboard visibility and focus are separate from character support")
    func keyboard() async throws {
        try await open("X")
        #expect(try await E2E.run("keyboard-state").contains("soft"))
        #expect(try await E2E.refusal("type 'X文'").error.contains("ASCII"))
        #expect(try await !matches())
        try await E2E.run("tap --label 'End editing'")
        #expect(try await E2E.run("keyboard-state").contains("hidden"))
        #expect(try await E2E.refusal("type X").code == "text_focus")
    }

    @Test("A web field reports the insertion", arguments: ["placeholder='Your name'", "value='Old '"])
    func web(content: String) async throws {
        try await E2E.launch(web: "<meta name=viewport content='width=device-width'><input aria-label=Name \(content) style='width:200px;height:60px;font-size:18px' autocapitalize=off autocorrect=off>", frame: [20, 120, 300, 240])
        try await E2E.waitUntil("the input appears") { try await E2E.run("ui").contains("Name") }
        try await E2E.run("tap --label Name")
        // Some input methods insert spaces, for example in a longer text.
        // This field uses the current keyboard, not the ASCII-only one.
        #expect(try await E2E.run("type Hello --json").contains("matched"))
    }

    @Test("Paste inserts Unicode or stops at a permission prompt")
    func paste() async throws {
        let text = "你好，世界🌱"
        try await open(text, placeholder: "Search")
        let result = try await CommandRunner.run(
            "'\(try TestHelpers.getSimUsePath())' paste '\(text)' --json --device '\(try E2E.variable("DEVICE_UDID"))' 2>/dev/null",
            allowFailure: true, timeout: 60)
        #expect(!result.output.contains(text))
        if result.exitCode == 0 {
            #expect(result.output.contains("matched"))
            #expect(try await matches())
        } else {
            try #require(result.output.contains("paste_permission"), "\(result.output)")
            #expect(try await !matches())
            print("Permission prompt observed. The insertion still needs a separate check.")
        }
    }
}
