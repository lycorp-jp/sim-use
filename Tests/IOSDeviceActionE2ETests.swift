// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

/// The loop of an agent: read the screen, act on a number, see the result.
/// Needs a physical iPhone or iPad: `make e2e-device`.
@Suite("Physical device actions that see their result", .serialized, .enabled(if: isDeviceE2EEnabled))
struct IOSDeviceActionE2ETests {
    typealias E2E = IOSDeviceE2E

    /// Runs `ui`, and returns the number of each element by its identifier or name.
    private func numbers() async throws -> [String: Int] {
        struct Answer: Decodable {
            struct Data: Decodable { let entries: [Entry] }
            struct Entry: Decodable { let aliases: Aliases; let uniqueId: String?; let label: String }
            struct Aliases: Decodable { let at: Int }
            let data: Data
        }
        let output = try await E2E.run("ui --json --no-raw")
        let entries = try JSONDecoder().decode(Answer.self, from: Data(output.utf8)).data.entries
        let names = entries.map { ($0.label, $0.aliases.at) } + entries.compactMap { entry in entry.uniqueId.map { ($0, entry.aliases.at) } }
        return Dictionary(names, uniquingKeysWith: { first, _ in first })
    }

    private func open(_ screen: String, showing label: String) async throws {
        try await E2E.open("\(try E2E.variable("SIM_USE_E2E_DEVICE_BUNDLE")) --launch-arg screen=\(screen)")
        try await E2E.run("wait --label '\(label)' --timeout 15")
    }

    // MARK: Numbers

    @Test("each number of one ui reaches its element")
    func manyNumbers() async throws {
        try await E2E.launch("dense-controls")
        let numbers = try await numbers()
        let ids = ["pair-edit-0", "pair-drop-0", "pair-edit-2", "pair-drop-4", "pair-edit-8", "pair-drop-16", "link-help-11", "link-terms-12"]
        let before = try await E2E.received("dense-controls").count
        for id in ids { try await E2E.run("tap @\(try #require(numbers[id])) --no-wait") }
        try await E2E.waitUntil("all taps arrive") { try await E2E.received("dense-controls").count >= before + ids.count }
        #expect(try await E2E.received("dense-controls").dropFirst(before).map { $0 } == ids.map(Optional.some))
    }

    @Test("a number follows its element to another place, and ends when the app starts again")
    func movedNumber() async throws {
        try await E2E.launch("reorder")
        let first = try #require(try await numbers()["save-first"])
        try await E2E.run("tap '#reorder' --no-wait")
        let before = try await E2E.received("reorder")
        try await E2E.run("tap @\(first) --no-wait")
        try await E2E.waitUntil("the tap arrives") { try await E2E.received("reorder").count > before.count }
        #expect(try await E2E.received("reorder").last == "save-first")

        try await E2E.launch("reorder")
        let count = try await E2E.received("reorder").count
        #expect(try await E2E.refusal("tap @\(first)").error.contains("foreground app changed"))
        #expect(try await E2E.received("reorder").count == count)
    }

    @Test("a number of an element behind a control is refused")
    func coveredNumber() async throws {
        let picture = E2E.isPad ? "named-64" : "cover-2"
        try await E2E.launch("images-scrolled")
        #expect(try await E2E.refusal("tap @\(try #require(try await numbers()[picture]))").code == "target_not_at_point")
    }

    @Test("a number reaches its element after a turn", .needsTurnByCommand)
    func turnedNumber() async throws {
        try await E2E.launch()
        try await E2E.turn(to: .landscapeLeft)
        let before = try await E2E.received("touch-record").count
        try await E2E.run("tap @\(try #require(try await numbers()["record-me"])) --no-wait")
        try await E2E.waitUntil("the button receives the tap") { try await E2E.received("touch-record").count > before }
        try await E2E.turn(to: .portrait)
    }

    @Test("a long press on a number holds the touch")
    func longPress() async throws {
        try await open("touch-control", showing: "Touch Control Playground")
        let title = try #require(try await numbers()["Touch Control Playground"])
        let output = try await E2E.run("long-press @\(title) --duration 1")
        #expect(output.contains("Long presses: 1"), "\(output)")
    }

    // MARK: Results

    @Test("an action gives the changes and numbers that can be used")
    func changes() async throws {
        try await open("batch-test", showing: "Trigger Delayed Element")
        try await E2E.run("ui")
        let output = try await E2E.run("tap --label 'Trigger Delayed Element' --expect 'Delayed Target' --expect-timeout 10")
        #expect(output.contains("confirmed: Button \"Delayed Target\" appeared after "), "\(output)")
        let number = try #require(output.firstMatch(of: #/\n\+ @(\d+) .*"Delayed Target"/#)?.1, "\(output)")
        let next = try await E2E.run("tap @\(number) --expect-label-contains 'target tapped'")
        #expect(next.contains("confirmed: "), "\(next)")
    }

    @Test("a result that does not come says that the input was sent, and a useless one sends nothing")
    func missingResult() async throws {
        try await E2E.launch()
        let missing = try await E2E.refusal("tap -x 200 -y 400 --expect 'Order placed' --expect-timeout 1")
        #expect(missing.error.contains("The action was sent once"), "\(missing.error)")
        try await E2E.requireTaps(at: [CGPoint(x: 200, y: 400)])
        let useless = try await E2E.refusal("tap -x 200 -y 400 --expect-gone 'Order placed'")
        #expect(useless.error.contains("Nothing was sent"), "\(useless.error)")
        try await E2E.requireTaps(at: [CGPoint(x: 200, y: 400)])
    }

    @Test("wait finds a late element, a missing one, and a screen that rests")
    func wait() async throws {
        try await open("batch-test", showing: "Trigger Delayed Element")
        try await E2E.run("tap --label 'Trigger Delayed Element' --no-wait")
        #expect(try await E2E.run("wait --label 'Delayed Target' --timeout 10").contains("found Button \"Delayed Target\""))
        #expect(try await E2E.run("wait --label 'No Such Element' --absent").contains("gone after"))
        #expect(try await E2E.run("wait --stable --timeout 10").contains("stable after"))
        let missing = try await E2E.refusal("wait --label 'No Such Element' --timeout 1")
        #expect(missing.error.contains("no element matched"), "\(missing.error)")
    }

    @Test("another app in front makes all numbers new")
    func otherApp() async throws {
        try await E2E.launch("keypad")
        try await E2E.run("ui")
        #expect(try await E2E.run("button home").contains("Another app is in front now"))
    }

    // MARK: Web pages

    /// The page is wider than the view, so iOS shows it smaller.
    @Test("numbers work on a web page with a scale, and the watch says that it does not renew them")
    func webPage() async throws {
        try await E2E.launch(web: """
        <meta name=viewport content="width=1200"><body style="margin:0">
        <script>for (let i = 0; i < 12; i++) document.write(`<p><button onclick="this.textContent='Done ${i}'">Item ${i}</button></p>`)</script>
        """, frame: [0, 200, 390, 400])
        try await E2E.run("wait --label 'Item 5' --timeout 15")
        let numbers = try await numbers()
        let output = try await E2E.run("tap @\(try #require(numbers["Item 5"]))")
        #expect(output.contains("Your earlier @N were not updated"), "\(output)")
        try await E2E.run("wait --label 'Done 5'")
        let confirmed = try await E2E.run("tap @\(try #require(numbers["Item 7"])) --expect 'Done 7' --expect-gone 'Item 7' --expect-timeout 10")
        #expect(confirmed.contains("\"Done 7\" appeared after "), "\(confirmed)")
    }
}
