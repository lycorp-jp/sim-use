// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

@Suite("Android Wait Tests", .serialized, .enabled(if: isAndroidE2EEnabled))
struct AndroidWaitTests {
    @Test("wait finds an element by resource id and by label")
    func findsElement() async throws {
        try await AndroidE2E.launch(screen: "text-input")
        let byId = try await AndroidE2E.run("wait --id focus_button --timeout 8")
        #expect(byId.output.contains("found "))
        let json = try await AndroidE2E.run("wait --id focus_button --element-type Button --json")
        #expect(json.output.contains("\"platform\":\"android\""))
        #expect(json.output.contains("\"condition\":\"present\""))
    }

    @Test("wait fails with the last screen when the element never appears")
    func timesOut() async throws {
        try await AndroidE2E.launch(screen: "text-input")
        let result = try await AndroidE2E.run("wait --label 'No Such Element' --timeout 1", allowFailure: true)
        #expect(result.exitCode != 0)
        #expect(result.output.contains("no element matched --label 'No Such Element'"))
        #expect(result.output.contains("Nothing was sent to the device"))
    }

    @Test("absent and stable hold on a resting screen")
    func absentAndStable() async throws {
        try await AndroidE2E.launch(screen: "text-input")
        let gone = try await AndroidE2E.run("wait --label 'No Such Element' --absent")
        #expect(gone.output.contains("gone after"))
        let stable = try await AndroidE2E.run("wait --stable --json --timeout 10")
        #expect(stable.output.contains("\"condition\":\"stable\""))
    }

    // The case the verb exists for: a `ui` sent right after a tap that
    // opens a screen can still print the old screen. Waiting for an
    // element of the new screen ends on the new screen.
    @Test("after a tap that opens a screen, wait for an element of the new screen")
    func waitsForTheNewScreen() async throws {
        try await AndroidE2E.launch(screen: "menu")
        try await AndroidE2E.run("tap '#menu_text_input'")
        let found = try await AndroidE2E.run("wait --id focus_button --timeout 8")
        #expect(found.output.contains("found "))
        let outline = try await AndroidE2E.describeUI()
        #expect(outline.entry(resourceId: "focus_button") != nil)
        #expect(outline.entry(resourceId: "menu_text_input") == nil)
    }
}
