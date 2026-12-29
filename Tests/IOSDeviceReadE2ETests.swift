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
            let webPage: WebPage?
        }
        struct WebPage: Decodable { let added, removed: Int; let isComplete: Bool }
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

    /// The Home Screen of an iPad with the App Library in the Dock gives no elements.
    @Test("the Home Screen gives elements or an error, never an empty success")
    func homeScreen() async throws {
        try await E2E.run("button home")
        try await Task.sleep(for: .seconds(2))
        let result = try await CommandRunner.run("""
        '\(try TestHelpers.getSimUsePath())' ui --json --no-raw --device '\(try E2E.variable("DEVICE_UDID"))' 2>/dev/null
        """, allowFailure: true, timeout: 60)
        if result.exitCode == 0 {
            struct Answer: Decodable { let data: Reading }
            #expect(try !JSONDecoder().decode(Answer.self, from: Data(result.output.utf8)).data.entries.isEmpty)
        } else {
            let failure = try JSONDecoder().decode(E2E.Failure.self, from: Data(result.output.utf8))
            #expect(result.exitCode == 1)
            #expect(failure.ok == false)
            #expect(failure.code == "nothing_to_read")
        }
        print("The Home Screen: exit code \(result.exitCode).")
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

    /// On an iPad the window of the keyboard does not turn with the screen.
    @Test("each key of a keyboard is at its place after a turn, and gets its tap", .needsTurnByCommand, arguments: IOSDeviceE2E.Orientation.turned)
    func keyboardAfterTurn(orientation: E2E.Orientation) async throws {
        try await E2E.launch()
        try await E2E.turn(to: orientation)
        try await E2E.launch("keypad")
        let scene = try await E2E.scene("keypad")
        check(try await read(), scene)
        let key = try #require(scene.elements.first { $0.id == "key-5" })
        #expect(try #require(try await read("--point \(key.center.x),\(key.center.y)").entries.first).frame.error(to: key.frame) <= 1)
        let before = try await E2E.received("keypad").count
        try await E2E.run("tap '#key-5'")
        try await E2E.waitUntil("the key receives the tap") { try await E2E.received("keypad").dropFirst(before) == ["key-5"] }

        try await E2E.launch("sheet-keyboard")
        let reading = try await read()
        let (first, last) = try (#require(reading.entries.first { $0.label == "q" }), #require(reading.entries.first { $0.label == "p" }))
        #expect(first.frame.y == last.frame.y && first.frame.x < last.frame.x)
        #expect(try await read("--point \(last.frame.x + last.frame.width / 2),\(last.frame.y + last.frame.height / 2)").entries.map(\.label) == ["p"])
        try await E2E.launch()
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

    // MARK: Web pages

    /// Rows of two buttons, at the left and the right edge of the view, 40 points apart.
    /// The name of a button has its row and column. "Item" is the name in the first view, and
    /// "Other" in the second one.
    private static let rows = 100
    private static func page(scrolledTo offset: Double) -> String {
        """
        <meta name=viewport content="width=device-width"><style>button{position:absolute;width:60px;height:20px;padding:0}</style>
        <body style="margin:0;height:\(rows * 40)px"><script>
        for (let i = 0; i < \(rows) * 2; i++) {
          const b = document.body.appendChild(document.createElement("button"))
          b.textContent = (location.hash === "#1" ? "Other " : "Item ") + Math.floor(i / 2) + "-" + i % 2
          b.style.top = Math.floor(i / 2) * 40 + 10 + "px"
          b.style[i % 2 ? "right" : "left"] = "10px"
        }
        scrollTo(0, \(offset))
        </script>
        """
    }

    /// From its second answer, the device lists the elements of a different part of the page.
    private func checkWebPage(frame: [Double], offset: Double, name: String = "Item") async throws {
        var expected: [String: [Double]] = [:]
        for row in 0..<Self.rows {
            let y = Double(row) * 40 + 10 - offset
            guard y + 20 > 0, y < frame[3] else { continue }
            for (column, x) in [10, frame[2] - 70].enumerated() { expected["\(name) \(row)-\(column)"] = [frame[0] + x, frame[1] + y, 60, 20] }
        }
        try await E2E.waitUntil("the page is loaded") { try await read().entries.contains { $0.label?.hasPrefix("\(name) ") == true } }
        for reading in 1...3 {
            let result = try await read()
            let found = result.entries.filter { $0.label?.hasPrefix("\(name) ") == true }
            #expect(found.compactMap(\.label).sorted() == expected.keys.sorted(), "reading \(reading): \(result.entries.count) elements, \(String(describing: result.deviceRead?.webPage))")
            for entry in found {
                guard let place = entry.label.flatMap({ expected[$0] }) else { continue }
                // After a scroll, the device reports the elements of a page up to 1.5 points too low.
                #expect(entry.frame.error(to: place) <= 2, "\(entry.label ?? "") is at \(place), read \(entry.frame)")
            }
            #expect(result.deviceRead?.webPage?.isComplete != false)
        }
    }

    @Test("a web page has the elements that are inside its view, in each reading", arguments: ["middle", "right", "bottom"], [0.0, 1000])
    func webPage(place: String, offset: Double) async throws {
        try await E2E.launch()
        let screen = try #require(try await read().screen)
        let frame = switch place {
        case "middle": [0, 250, screen.width, 400]
        case "right": [screen.width / 2, 150, screen.width / 2, 400]
        // Nothing of the page is in the rectangle that the device uses.
        default: [0, screen.height - 330, screen.width, 300]
        }
        try await E2E.launch(web: Self.page(scrolledTo: offset), frame: frame)
        try await checkWebPage(frame: frame, offset: offset)
    }

    /// The device lists the elements of both, one page after the other. Only the second page is corrected.
    @Test("a web page at the corner and one below it each have the elements that are inside their view", arguments: [true, false])
    func twoWebPages(isCornerFirst: Bool) async throws {
        try await E2E.launch()
        let screen = try #require(try await read().screen)
        let corner = [0, 0, screen.width, 290], below = [100, 300, screen.width - 100, 500]
        let frames = isCornerFirst ? [corner, below] : [below, corner]
        try await E2E.launch(web: Self.page(scrolledTo: 0), frame: frames[0], frames[1])
        try await checkWebPage(frame: frames[0], offset: 0)
        try await checkWebPage(frame: frames[1], offset: 0, name: "Other")
    }

    @Test("a web page has the elements that are inside its view after a turn", .needsTurnByCommand)
    func webPageAfterTurn() async throws {
        let frame = [100.0, 250, 300, 400]
        try await E2E.launch()
        try await E2E.turn(to: .landscapeLeft)
        try await E2E.launch(web: Self.page(scrolledTo: 1000), frame: frame)
        try await checkWebPage(frame: frame, offset: 1000)
        try await E2E.launch()
        try await E2E.turn(to: .portrait)
    }

    @Test("an app that is not signed for development is read")
    func systemApp() async throws {
        try await E2E.open("com.apple.Preferences")
        try await E2E.waitUntil("Settings is on the screen") { try await read().entries.count > 5 }
        // The device still reads Settings by itself. If iOS suspends Settings
        // before the end, the service hangs, and with it all tests after this one.
        // See "The service of the device can stop to answer" in docs/ai/070-device-ui-with-frames/002-actions.md
        try await Task.sleep(for: .seconds(5))
    }
}
