// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

// The rules that start a deep read come from the trees of a few iOS versions.
// A new version can change such a tree without an error anywhere: `ui` then
// misses elements again, or each read of a page becomes slower. These tests
// name the page, the old signs and the new ones (docs/ai/023-deep-read).
@Suite("Deep Read Tests", .serialized, .enabled(if: isE2EEnabled))
struct DeepReadTests {
    struct Page: CustomTestStringConvertible {
        /// A screen of the playground, or the bundle identifier of a system app.
        let name: String
        let iPhone: [String]
        let iPad: [String]
        /// The deeper tree has elements that the normal read misses.
        var gains = false
        var testDescription: String { name }
    }

    static let pages = [
        Page(name: "baseline-dense-controls", iPhone: ["tab"], iPad: ["tab"], gains: true),
        Page(name: "deep-read-date", iPhone: ["date"], iPad: ["date"], gains: true),
        Page(name: "deep-read-group", iPhone: ["generic"], iPad: ["generic"], gains: true),
        // The number of places on a map changes, so only the signs are compared.
        Page(name: "com.apple.Maps", iPhone: ["map", "fallback"], iPad: ["fallback"]),
        // The known page on iPad where the deep read adds nothing.
        Page(name: "com.apple.Preferences", iPhone: [], iPad: ["fallback"]),
        Page(name: "baseline-small-icons", iPhone: [], iPad: []),
    ]

    private struct Read {
        let app: String?
        let signals: [String]
        let outcome: String
        let elements: Set<String>
        /// The elements that only the deep read found.
        let marked: Set<String>
        let isPad: Bool
    }

    private func open(_ page: String, udid: String) async throws {
        if page == "com.apple.Maps" {
            // On a new simulator, permission prompts and a page about notifications cover the map.
            // The page comes only when Maps starts for the first time. With the location, the dot
            // of the user is one more sign, and it comes only after some time.
            for service in ["location", "contacts"] {
                _ = try await CommandRunner.run("xcrun simctl privacy \(udid) revoke \(service) \(page)")
            }
            try await start(page, udid: udid)
        }
        try await start(page, udid: udid)
    }

    private func start(_ page: String, udid: String) async throws {
        if page.hasPrefix("com.apple.") {
            _ = try await CommandRunner.run("xcrun simctl launch --terminate-running-process \(udid) \(page)")
            // Until the app is in front, a read is one of the page before it or of the Dock.
            for _ in 0..<20 where try await read("off", udid: udid).app != page {
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        } else {
            try await TestHelpers.launchPlaygroundApp(to: page, simulatorUDID: udid)
        }
        _ = try? await TestHelpers.runSimUseCommand("wait --stable --timeout 15 --deep-read off", simulatorUDID: udid)
    }

    private func read(_ mode: String, udid: String) async throws -> Read {
        let result = try await TestHelpers.runSimUseCommand("ui --json --no-raw --deep-read \(mode)", simulatorUDID: udid)
        let envelope = try #require(try JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
        let data = try #require(envelope["data"] as? [String: Any])
        let report = try #require(data["deepRead"] as? [String: Any])
        let entries = try #require(data["entries"] as? [[String: Any]])
        let screen = try #require(data["screen"] as? [String: Any])
        func names(_ entries: [[String: Any]]) -> Set<String> {
            // The clock of the status bar can change between two reads.
            Set(entries.map { "\($0["role"] ?? "") \($0["label"] ?? "")" }.filter {
                $0.range(of: #"^StaticText \d{1,2}:\d{2}(\s?[AP]M)?$"#, options: .regularExpression) == nil
            })
        }
        return Read(
            app: data["appPackage"] as? String,
            signals: try #require(report["signals"] as? [String]),
            outcome: try #require(report["outcome"] as? String),
            elements: names(entries),
            marked: names(entries.filter { $0["deep"] as? Bool == true }),
            isPad: min(try #require(screen["width"] as? Int), try #require(screen["height"] as? Int)) > 600
        )
    }

    @Test("a page has the expected signs, and a deep read adds what it should", arguments: pages)
    func signs(page: Page) async throws {
        let udid = try TestHelpers.requireSimulatorUDID()
        try await open(page.name, udid: udid)

        // A permission prompt can cover Maps after it settles or between the two reads.
        func readPage(_ mode: String) async throws -> Read {
            let snapshot = try await read(mode, udid: udid)
            if page.name == "com.apple.Maps" {
                try #require(snapshot.app == page.name, """
                Expected Maps in the foreground for --deep-read \(mode), but got \(snapshot.app ?? "no app identifier"). \
                Check for a permission prompt before you run the test again.
                """)
            }
            return snapshot
        }

        let normal = try await readPage("off")
        let expected = normal.isPad ? page.iPad : page.iPhone
        #expect(normal.signals == expected, """
        \(page.name) on \(normal.isPad ? "iPad" : "iPhone"): the signs changed from \(expected) to \(normal.signals). \
        Before you change the expected value, see "When a sign changes" in docs/ai/023-deep-read.
        """)
        #expect(normal.outcome == "not_read")

        let automatic = try await readPage("auto")
        #expect(automatic.outcome == (expected.isEmpty ? "not_read" : "read"), "\(page.name): auto")

        guard page.gains else { return }
        let deep = try await readPage("on")
        #expect(deep.outcome == "read", "\(page.name): on")
        #expect(deep.marked == deep.elements.subtracting(normal.elements), "\(page.name): the elements with the mark `deep`")
        #expect(!deep.elements.subtracting(normal.elements).isEmpty,
                "\(page.name): the deep read finds no more than the normal one, so the rule for \(expected) may not be needed any more")
        #expect(automatic.elements == deep.elements, "\(page.name): auto and on differ")
    }

    @Test("an action compares the screen in the way of the last read", arguments: ["on", "off"])
    func actionKeepsTheMode(mode: String) async throws {
        let udid = try TestHelpers.requireSimulatorUDID()
        try await open("baseline-dense-controls", udid: udid)
        let result = try await TestHelpers.runSimUseCommand("ui --json --no-raw --deep-read \(mode)", simulatorUDID: udid)
        let envelope = try #require(try JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
        let entries = try #require((envelope["data"] as? [String: Any])?["entries"] as? [[String: Any]])
        // Only the deeper tree has the segment. The page stays the same after a tap.
        let target = try #require(entries.first { $0["label"] as? String == (mode == "on" ? "Week" : "Edit 0") })
        let alias = try #require((target["aliases"] as? [String: Any])?["at"] as? Int)

        let tap = try await TestHelpers.runSimUseCommand("tap '@\(alias)'", simulatorUDID: udid)
        #expect(tap.output.contains("no change compared with your last read"), "\(tap.output)")
    }

    // A normal hit-test on this button returns the header of the date picker around it.
    @Test("a button that only a deep read finds in a control gets a tap by number")
    func partOfAControl() async throws {
        let udid = try TestHelpers.requireSimulatorUDID()
        try await open("deep-read-date", udid: udid)
        func entry(_ label: String) async throws -> [String: Any] {
            let result = try await TestHelpers.runSimUseCommand("ui --json --no-raw", simulatorUDID: udid)
            let envelope = try #require(try JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
            let entries = try #require((envelope["data"] as? [String: Any])?["entries"] as? [[String: Any]])
            return try #require(entries.first { $0["label"] as? String == label })
        }
        let next = try await entry("Next Month")
        let alias = try #require((next["aliases"] as? [String: Any])?["at"] as? Int)
        try await TestHelpers.runSimUseCommand("tap '@\(alias)'", simulatorUDID: udid)
        #expect(try await entry("Month")["value"] as? String == "August 2026")
    }
}
