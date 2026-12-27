// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import Testing

/// Compares `ui` with the places that UIKit gives in the Playground.
/// Needs a physical iPhone or iPad: `make e2e-device`.
@Suite("Physical device reading", .serialized, .enabled(if: isDeviceE2EEnabled))
struct IOSDeviceReadE2ETests {
    typealias E2E = IOSDeviceE2E

    struct Reading: Decodable {
        struct Frame: Decodable {
            let x, y, width, height: Double

            /// The largest difference of an edge.
            func error(to other: [Double]) -> Double {
                [x - other[0], y - other[1], x + width - other[0] - other[2], y + height - other[1] - other[3]].map(abs).max()!
            }
        }
        struct Entry: Decodable {
            let label: String?
            let uniqueId: String?
            let frame: Frame
        }
        struct Report: Decodable {
            let method: String
            let reconnected: Bool?
        }
        struct Screen: Decodable { let width, height: Double }

        let entries: [Entry]
        let screen: Screen?
        let orientation: String?
        let deviceRead: Report?

        func entry(of element: E2E.Scene.Element) -> Entry? {
            entries.first { $0.uniqueId == element.id }
                ?? entries.filter { $0.label == element.name }.min { $0.frame.error(to: element.frame) < $1.frame.error(to: element.frame) }
        }
    }

    private func read(_ arguments: String = "") async throws -> Reading {
        struct Answer: Decodable { let data: Reading }
        let output = try await E2E.run("ui --json --no-raw \(arguments)")
        let reading = try JSONDecoder().decode(Answer.self, from: Data(output.utf8)).data
        try #require(reading.deviceRead?.method == "frames")
        return reading
    }

    private func check(_ reading: Reading, _ scene: E2E.Scene) {
        #expect([reading.screen?.width, reading.screen?.height] == scene.screen)
        // iOS does not report a link inside a text, also not on a simulator.
        for element in scene.elements where !element.tags.contains("offscreen") && !element.tags.contains("inline") {
            let entry = reading.entry(of: element)
            switch element.expect {
            case "listed":
                guard let entry else {
                    Issue.record("\(element.id) is not listed")
                    continue
                }
                #expect(
                    entry.frame.error(to: element.frame) <= 1 || element.visible.map { entry.frame.error(to: $0) <= 1 } == true,
                    "\(element.id) is at \(element.visible ?? element.frame), read \(entry.frame)")
            case "absent":
                #expect(entry == nil, "\(element.id) cannot be touched, but is listed")
            default: break
            }
        }
    }

    @Test("each element is at its place", arguments: [
        "dense-controls", "dense-controls-scrolled", "images", "images-scrolled", "keypad",
        "sheet", "sheet-scrolled", "sheet-keyboard", "popover", "menu", "alert", "dialog", "plain-dialog",
    ])
    func positions(scene name: String) async throws {
        try await E2E.launch(name)
        check(try await read(), try await E2E.scene(name))
    }

    @Test("each element is at its place after a turn", .needsTurnByCommand, arguments: IOSDeviceE2E.Orientation.turned)
    func positionsAfterTurn(orientation: E2E.Orientation) async throws {
        try await E2E.launch()
        try await E2E.turn(to: orientation)
        let reading = try await read()
        #expect(reading.orientation == orientation.interfaceName)
        let scene = try await E2E.scene()
        check(reading, scene)
        try await checkPoint(scene)
        try await E2E.turn(to: .portrait)
    }

    @Test("--point finds the element at that point")
    func point() async throws {
        try await E2E.launch()
        try await checkPoint(try await E2E.scene())
    }

    private func checkPoint(_ scene: E2E.Scene) async throws {
        let button = try #require(scene.elements.first { $0.id == "record-me" })
        let reading = try await read("--point \(button.center.x),\(button.center.y)")
        #expect(reading.entries.map(\.uniqueId) == ["record-me"])
        #expect(try #require(reading.entries.first).frame.error(to: button.frame) <= 1)
    }

    @Test("a point outside the screen is refused")
    func offScreen() async throws {
        #expect(try await E2E.refusal("ui --point 5000,10").code == "point_off_screen")
    }

    @Test("many readings in sequence give the same answer")
    func sequence() async throws {
        try await E2E.launch("dense-controls")
        let scene = try await E2E.scene("dense-controls")
        let start = Date()
        var reconnected = 0
        for _ in 0..<10 {
            let reading = try await read()
            check(reading, scene)
            reconnected += reading.deviceRead?.reconnected == true ? 1 : 0
        }
        print("10 readings in \(Date().timeIntervalSince(start)) s, \(reconnected) with a second connection.")
    }

    @Test("an app that is not signed for development is read")
    func systemApp() async throws {
        try await E2E.open("com.apple.Preferences")
        try await E2E.waitUntil("Settings is on the screen") { try await read().entries.count > 5 }
    }
}
