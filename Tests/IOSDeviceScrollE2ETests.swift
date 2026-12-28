// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

/// Scrolls to a target, and the gesture presets.
/// Needs a physical iPhone or iPad: `make e2e-device`.
@Suite("Physical device scrolls and gestures", .serialized, .enabled(if: isDeviceE2EEnabled))
struct IOSDeviceScrollE2ETests {
    typealias E2E = IOSDeviceE2E

    /// Opens a screen of the Playground, or its menu.
    private func open(_ screen: String? = nil, showing label: String) async throws {
        try await E2E.open(try E2E.variable("SIM_USE_E2E_DEVICE_BUNDLE") + (screen.map { " --launch-arg screen=\($0)" } ?? ""))
        try await E2E.run("wait --label '\(label)' --timeout 15")
    }

    /// The number of the element that `scroll` found.
    private func found(_ output: String) throws -> Int {
        try #require(output.firstMatch(of: #/Found @(\d+) /#).flatMap { Int($0.1) }, "\(output)")
    }

    @Test("a scroll finds a row of a list in both directions, and its number can be used")
    func list() async throws {
        try await open(showing: "sim-use Playground")
        try await E2E.run("scroll down --until-label-contains 'Transition Test' --timeout 40")
        try await E2E.run("scroll up")
        let output = try await E2E.run("scroll up --until-label-contains 'Tap Test' --timeout 40")
        try await E2E.run("tap @\(try found(output)) --no-wait")
        try await E2E.run("wait --label 'Tap Count: 0' --timeout 10")
    }

    @Test("a target that does not exist ends at the end of the list")
    func missing() async throws {
        try await open(showing: "sim-use Playground")
        let failure = try await E2E.refusal("scroll down --until 'No such row' --timeout 50 --max-scrolls 10")
        #expect(failure.error.contains("scroll_end: "), "\(failure.error)")
    }

    @Test("a scroll finds an element of a web page, and its number can be used")
    func webPage() async throws {
        try await E2E.launch(web: """
        <meta name=viewport content="width=device-width"><body style="margin:0">
        <script>for (let i = 0; i < 80; i++) document.write(`<p><button onclick="this.textContent='Done ${i}'">Item ${i}</button></p>`)</script>
        """, frame: [0, 100, 390, 600])
        try await E2E.run("wait --label 'Item 3' --timeout 15")
        let output = try await E2E.run("scroll down --until 'Item 30' --in 0,100,390,600 --timeout 50")
        try await E2E.run("tap @\(try found(output)) --no-wait")
        try await E2E.run("wait --label 'Done 30' --timeout 10")
    }

    @Test("a preset gives the app the gesture that it names", arguments: ["pinch-out", "pinch-in", "scroll-up", "scroll-left"])
    func preset(_ name: String) async throws {
        try await open("gesture-presets", showing: "Latest Gesture: None")
        try await E2E.run("gesture \(name)")
        try await E2E.run("wait --label 'Latest Gesture: \(name)' --timeout 10")
    }

    @Test("a swipe from the left edge goes back")
    func back() async throws {
        try await open("gesture-presets", showing: "Latest Gesture: None")
        try await E2E.run("gesture swipe-from-left-edge --no-wait")
        try await E2E.run("wait --label 'Latest Gesture: None' --absent --timeout 10")
        try await E2E.run("wait --label 'sim-use Playground' --timeout 10")
    }
}
