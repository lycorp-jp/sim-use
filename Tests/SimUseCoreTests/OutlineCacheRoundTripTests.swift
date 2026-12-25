// SPDX-License-Identifier: Apache-2.0
import XCTest
@testable import SimUseCore

final class OutlineCacheRoundTripTests: XCTestCase {

    func testWriteAndReadRoundTrip() throws {
        let entries = [
            Outline.Entry(
                aliases: .init(at: 1),
                role: "Button",
                label: "Log in",
                frame: .init(x: 100, y: 200, width: 300, height: 80),
                region: .init(kind: "Content"),
                states: [],
                uniqueId: "login_button"
            )
        ]
        let outline = Outline(
            text: "App: LINE  1080x1920\n\n[Content  y=120..1800]\n  @1  Button  \"Log in\"  #login_button  (100,200 300x80)\n",
            entries: entries,
            lists: [],
            screen: .init(x: 0, y: 0, width: 1080, height: 1920),
            appLabel: "LINE"
        )
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sim-use-core-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        try OutlineCache.write(outline: outline, udid: "emulator-5554", home: tmp)
        let payload = try OutlineCache.read(udid: "emulator-5554", home: tmp)

        XCTAssertEqual(payload.version, OutlineCache.currentVersion)
        XCTAssertEqual(payload.udid, "emulator-5554")
        XCTAssertEqual(payload.entries.count, 1)
        XCTAssertEqual(payload.entries[0].aliases.at, 1)
        XCTAssertEqual(payload.entries[0].label, "Log in")
        XCTAssertEqual(payload.entries[0].x, 250)
        XCTAssertEqual(payload.entries[0].y, 240)
        XCTAssertEqual(payload.screen.width, 1080)
    }

    /// Later commands read the screen as the last `ui` did, also after an
    /// action gave new numbers. Otherwise they report elements as new or gone
    /// that only the other way to read has.
    func testLaterCommandsInheritTheDeepReadMode() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("sim-use-core-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let outline = Outline(
            text: "", entries: [], lists: [], screen: .init(x: 0, y: 0, width: 400, height: 800), appLabel: "App")
        let noFlag = try DeepReadOptions.parse([])
        XCTAssertEqual(noFlag.mode(afterLastReadOf: "device", home: home), .auto)

        for mode in DeepReadMode.allCases {
            let payload = OutlineCache.makePayload(outline: outline, udid: "device", deepRead: mode)
            try OutlineCache.writePayload(payload.renumbered([:], highest: 7), udid: "device", home: home)
            XCTAssertEqual(noFlag.mode(afterLastReadOf: "device", home: home), mode)
            XCTAssertEqual(ActionSettle.Baseline.read(udid: "device", home: home).deepRead, mode)
        }
        XCTAssertEqual(try DeepReadOptions.parse(["--deep-read", "on"]).mode(afterLastReadOf: "device", home: home), .on)
        XCTAssertThrowsError(try DeepReadOptions.parse(["--deep-read", "always"]))
    }

    func testDeepReadLine() {
        func line(_ mode: DeepReadMode, _ signals: [String], _ outcome: DeepReadReport.Outcome, _ confirmed: Int = 0) -> String? {
            DeepReadReport(mode: mode, signals: signals, outcome: outcome, confirmed: confirmed).line
        }
        XCTAssertNil(line(.auto, [], .notRead))
        XCTAssertNil(line(.off, ["map"], .notRead))
        XCTAssertEqual(line(.auto, ["map", "fallback"], .read, 18), "Deep read: map, fallback; 18 elements confirmed")
        XCTAssertEqual(line(.on, ["tab"], .read, 1), "Deep read: on; 1 element confirmed")
        XCTAssertEqual(
            line(.auto, ["tab"], .screenChanged),
            "Deep read: tab; nothing added, the screen changed during the read. "
                + "After the transition, run `sim-use ui --device <UDID>` and use the new numbers."
        )
        XCTAssertEqual(line(.on, [], .failed), "Deep read: on; failed, this is the normal read")
    }

    /// Every `ui` after the first overwrites an existing cache file, so the
    /// replace path must hold alongside the first-write path above.
    func testSecondWriteReplacesFirst() throws {
        func outline(label: String) -> Outline {
            Outline(
                text: "@1  Button  \"\(label)\"\n",
                entries: [
                    Outline.Entry(
                        aliases: .init(at: 1),
                        role: "Button",
                        label: label,
                        frame: .init(x: 0, y: 0, width: 10, height: 10),
                        region: .init(kind: "Content"),
                        states: [],
                        uniqueId: nil
                    )
                ],
                lists: [],
                screen: .init(x: 0, y: 0, width: 1080, height: 1920),
                appLabel: "App"
            )
        }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sim-use-core-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        try OutlineCache.write(outline: outline(label: "First"), udid: "emulator-5554", home: tmp)
        try OutlineCache.write(outline: outline(label: "Second"), udid: "emulator-5554", home: tmp)
        let payload = try OutlineCache.read(udid: "emulator-5554", home: tmp)

        XCTAssertEqual(payload.entries.map(\.label), ["Second"])
    }

    func testReadMissingThrowsMissingError() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sim-use-core-test-\(UUID().uuidString)", isDirectory: true)
        XCTAssertThrowsError(try OutlineCache.read(udid: "emulator-9999", home: tmp)) { error in
            guard let readError = error as? OutlineCache.ReadError else {
                XCTFail("Expected OutlineCache.ReadError, got \(error)")
                return
            }
            switch readError {
            case .missing: break
            default: XCTFail("Expected .missing, got \(readError)")
            }
        }
    }
}