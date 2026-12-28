// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

@Suite("Android Tap Tests", .serialized, .enabled(if: isAndroidE2EEnabled))
struct AndroidTapTests {
    @Test("Tap by #resource-id registers on the tap area")
    func tapByResourceId() async throws {
        try await AndroidE2E.launch(screen: "tap-test")
        try await AndroidE2E.run("tap '#tap_test_area'")

        let ui = try await AndroidE2E.waitForOutline {
            AndroidE2E.trailingInt($0.label(resourceId: "tap_count")) == 1
        }
        #expect(AndroidE2E.trailingInt(ui.label(resourceId: "tap_count")) == 1)
    }

    @Test("Tap by coordinates echoes the tapped point in pixels")
    func tapByCoordinates() async throws {
        try await AndroidE2E.launch(screen: "tap-test")
        let area = try #require(try await AndroidE2E.describeUI().entry(resourceId: "tap_test_area"))
        let cx = area.frame.x + area.frame.width / 2
        let cy = area.frame.y + area.frame.height / 2

        try await AndroidE2E.run("tap -x \(cx) -y \(cy)")

        // Wait until both the counter and the coordinate echo have settled.
        let ui = try await AndroidE2E.waitForOutline {
            AndroidE2E.trailingInt($0.label(resourceId: "tap_count")) == 1
                && (AndroidE2E.trailingValue($0.label(resourceId: "last_tap_coordinates")) ?? "-") != "-"
        }
        #expect(AndroidE2E.trailingInt(ui.label(resourceId: "tap_count")) == 1)

        // The playground echoes raw screen coordinates, which equal the
        // dispatched pixels; allow a couple px of rounding slack.
        let coords = AndroidE2E.trailingValue(ui.label(resourceId: "last_tap_coordinates")) ?? ""
        let parts = coords.split(separator: ",").compactMap { Int($0) }
        try #require(parts.count == 2, "expected 'x,y', got '\(coords)'")
        #expect(abs(parts[0] - cx) <= 5)
        #expect(abs(parts[1] - cy) <= 5)
    }

    @Test("A popup that lets touches through is listed with its page", arguments: ["plain", "focus"])
    func popupAbovePage(kind: String) async throws {
        try await AndroidE2E.launch(screen: "tap-test", popup: kind)
        let before = try await AndroidE2E.waitForOutline { $0.entries.contains { $0.label == "Popup button" } }
        #expect(before.entry(resourceId: "tap_test_area") != nil)

        try await AndroidE2E.run("tap '#tap_test_area'")
        let page = try await AndroidE2E.waitForOutline {
            AndroidE2E.trailingInt($0.label(resourceId: "tap_count")) == 1
        }
        #expect(AndroidE2E.trailingInt(page.label(resourceId: "tap_count")) == 1)

        try await AndroidE2E.run("tap --label 'Popup button'")
        let popup = try await AndroidE2E.waitForOutline { $0.entries.contains { $0.label == "Popup tapped" } }
        #expect(popup.entries.contains { $0.label == "Popup tapped" })
        #expect(AndroidE2E.trailingInt(popup.label(resourceId: "tap_count")) == 1)
    }

    @Test("Long-press registers as a long press and not a tap")
    func longPressDistinguishedFromTap() async throws {
        try await AndroidE2E.launch(screen: "tap-test")
        let area = try #require(try await AndroidE2E.describeUI().entry(resourceId: "tap_test_area"))
        let cx = area.frame.x + area.frame.width / 2
        let cy = area.frame.y + area.frame.height / 2

        // Default long-press hold is 0.8s, well past Android's long-press
        // timeout, so the GestureDetector fires onLongPress — never onTap.
        try await AndroidE2E.run("long-press -x \(cx) -y \(cy)")

        let ui = try await AndroidE2E.waitForOutline {
            AndroidE2E.trailingInt($0.label(resourceId: "long_press_count")) == 1
        }
        #expect(AndroidE2E.trailingInt(ui.label(resourceId: "long_press_count")) == 1)
        #expect(AndroidE2E.trailingInt(ui.label(resourceId: "tap_count")) == 0)
    }

    @Test("a tap that opens a screen prints what changed, with numbers that work")
    func tapPrintsWhatChanged() async throws {
        try await AndroidE2E.launch(screen: "menu")
        _ = try await AndroidE2E.describeUI()
        let tap = try await AndroidE2E.run("tap '#menu_text_input'")
        #expect(tap.output.contains("sent, changed:"), "Output: \(tap.output)")

        // The new screen's button is in the changed lines with its new
        // number, and that number can be tapped without another `ui`.
        let line = try #require(
            tap.output.split(separator: "\n").first { $0.hasPrefix("+ @") && $0.contains("#focus_button") },
            "Output: \(tap.output)"
        )
        let alias = try #require(line.split(separator: " ").dropFirst().first)
        let second = try await AndroidE2E.run("tap \(alias)", allowFailure: true)
        #expect(second.exitCode == 0, "Output: \(second.output)")

        // `--no-wait` prints only that the action was sent.
        try await AndroidE2E.launch(screen: "menu")
        _ = try await AndroidE2E.describeUI()
        let plain = try await AndroidE2E.run("tap '#menu_text_input' --no-wait")
        #expect(!plain.output.contains("sent,"))
    }

    // How many taps were sent is counted by the app.
    @Test("a named result is confirmed or refused, and the tap is sent once at most")
    func expectedResult() async throws {
        try await AndroidE2E.launch(screen: "tap-test")
        let before = try #require(try await AndroidE2E.describeUI().label(resourceId: "tap_count"))
        let after = before.replacingOccurrences(of: "0", with: "1")

        let refused = try await AndroidE2E.run("tap '#tap_test_area' --expect '\(before)' --json", allowFailure: true)
        #expect(refused.exitCode == 1)
        #expect(refused.output.contains("\"sent\":false"), "Output: \(refused.output)")

        let confirmed = try await AndroidE2E.run("tap '#tap_test_area' --expect '\(after)' --expect-gone '\(before)'")
        #expect(confirmed.output.contains("\"\(after)\" appeared after "), "Output: \(confirmed.output)")
        #expect(confirmed.output.contains("\"\(before)\" went away after "), "Output: \(confirmed.output)")

        let missing = try await AndroidE2E.run(
            "tap '#tap_test_area' --expect 'Order placed' --expect-timeout 1 --json", allowFailure: true)
        #expect(missing.exitCode == 1)
        #expect(missing.output.contains("\"sent\":true"), "Output: \(missing.output)")
        #expect(AndroidE2E.trailingInt(try await AndroidE2E.describeUI().label(resourceId: "tap_count")) == 2)
    }

    @Test("a page change is confirmed when the element of the old page is gone, also in the android namespace")
    func expectedPageChange() async throws {
        try await AndroidE2E.launch(screen: "menu")
        let label = try #require(try await AndroidE2E.describeUI().label(resourceId: "menu_text_input"))
        let result = try await AndroidE2E.run("android tap '#menu_text_input' --expect-gone '\(label)'")
        #expect(result.output.contains("went away after "), "Output: \(result.output)")
        #expect(try await AndroidE2E.describeUI().entry(resourceId: "focus_button") != nil)
    }
}
