// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import SimUseCore

private struct ReadFailed: LocalizedError {
    var errorDescription: String? { "bridge closed" }
}

/// A screen on a clock that only moves when the code under test sleeps
/// or reads.
private final class Stage: @unchecked Sendable {
    var time: TimeInterval = 0
    var reads = 0
    var failReads = false
    /// Reads fail from this time on.
    var failFrom: TimeInterval?
    let screen: (TimeInterval) -> [Outline.Entry]

    init(screen: @escaping (TimeInterval) -> [Outline.Entry]) { self.screen = screen }

    func observe(baseline: [Outline.Entry]?, settings: ActionSettle.Settings) async -> ActionSettle.Result {
        await ActionSettle.observe(
            baseline: baseline?.map(OutlineDiff.Item.init),
            settings: settings,
            now: { self.time },
            sleep: { self.time += $0 },
            fetch: {
                self.reads += 1
                if self.failReads || self.failFrom.map({ self.time >= $0 }) == true { throw ReadFailed() }
                let entries = self.screen(self.time)
                self.time += 0.1
                return WaitSnapshot(appLabel: "Fixture", entries: entries)
            }
        )
    }
}

private func entry(_ label: String, role: String = "Button", at: Int, y: Int = 0, value: String? = nil) -> Outline.Entry {
    Outline.Entry(
        aliases: Outline.Aliases(at: at), role: role, label: label,
        frame: Outline.Frame(x: 0, y: y, width: 100, height: 40),
        region: Outline.Region(kind: "content"), states: [], value: value
    )
}

private let quick = ActionSettle.Settings(quiet: 0.3, timeout: 3)

@Suite("ActionSettle")
struct ActionSettleTests {
    @Test("a new screen is reported as changed, with lines and usable numbers")
    func changed() async {
        let before = [entry("Loading", role: "StaticText", at: 1), entry("Back", at: 2, y: 800)]
        let stage = Stage { _ in [entry("Done", at: 1, y: 100), entry("Back", at: 2, y: 800)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.added == 1 && result.observation.removed == 1)
        #expect(result.observation.lines == ["+ @1  Button  \"Done\"  (0,100 100x40)", "- was @1  StaticText  \"Loading\""])
        #expect(result.observation.aliasesUsable)
        #expect(result.settled?.entries.count == 2)
        #expect(result.observation.text.hasPrefix("sent, changed: +1 -1 compared with your last read"))
    }

    @Test("the same screen is no change, and the text does not claim that nothing happened")
    func noChange() async {
        let screen = [entry("Save", at: 1)]
        let stage = Stage { _ in screen }
        let result = await stage.observe(baseline: screen, settings: quick)
        #expect(result.observation.outcome == .noChange)
        #expect(result.observation.text.contains("does not prove that the action had no effect"))
        #expect(result.observation.text.contains("sim-use wait"))
    }

    @Test("a result that starts after the quiet time but within the idle time is seen")
    func slowStart() async {
        let before = [entry("Submit", at: 1)]
        let stage = Stage { $0 < 0.8 ? before : before + [entry("Thanks", role: "StaticText", at: 2, y: 100)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.added == 1)
        #expect(result.observation.aliasesUsable)
    }

    @Test("a result that arrives after the idle time is not seen: no change, with the advice to wait")
    func lateResult() async {
        let before = [entry("Submit", at: 1)]
        let stage = Stage { $0 < 2.0 ? before : before + [entry("Thanks", role: "StaticText", at: 2, y: 100)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .noChange)
        #expect(result.observation.seconds >= 1.0)
        #expect(result.observation.seconds < 2.0)
    }

    @Test("a change that was seen needs only the quiet time, not the idle time")
    func seenChangeIsQuick() async {
        let before = [entry("Submit", at: 1)]
        let stage = Stage { $0 < 0.05 ? before : [entry("Done", at: 1)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.seconds < 1.0)
    }

    @Test("only the numbers moved: changed, with the renumbering")
    func renumberedOnly() async {
        let before = [entry("Save", at: 1), entry("Delete", at: 2, y: 50)]
        let stage = Stage { _ in [entry("Save", at: 2), entry("Delete", at: 3, y: 50)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.renumbered == ["@1..@2 are now @2..@3"])
        #expect(result.observation.text.contains("renumbered: @1..@2 are now @2..@3"))
    }

    @Test("a screen that keeps changing is not settled and gives no numbers")
    func notSettled() async {
        let stage = Stage { [entry("Tick \(Int($0 * 10))", at: 1)] }
        let result = await stage.observe(baseline: [entry("Tick", at: 1)], settings: quick)
        #expect(result.observation.outcome == .notSettled)
        #expect(!result.observation.aliasesUsable)
        #expect(result.settled == nil)
        #expect(result.observation.text.contains("Your earlier @N may no longer be right"))
    }

    @Test("a screen that only lost most of its elements is watched until the next screen comes")
    func emptyScreenBetweenTwoScreens() async {
        let home = [entry("Maps", at: 1), entry("Photos", at: 2, y: 50), entry("Settings", at: 3, y: 100), entry("Clock", role: "StaticText", at: 4, y: 800)]
        let bar = [entry("Clock", role: "StaticText", at: 1, y: 800)]
        let app = bar + [entry("General", at: 2, y: 300)]
        let stage = Stage { $0 < 2.0 ? bar : app }
        let result = await stage.observe(baseline: home, settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.added == 1 && result.observation.removed == 3)
        #expect(result.observation.emptied == nil)
        #expect(result.observation.aliasesUsable)
        #expect(result.observation.seconds >= 2.0)
    }

    @Test("a screen that stays without most of its elements gives no numbers and says that it may be loading")
    func emptyScreenUntilTheLimit() async {
        let home = [entry("Maps", at: 1), entry("Photos", at: 2, y: 50), entry("Settings", at: 3, y: 100), entry("Clock", role: "StaticText", at: 4, y: 800)]
        let stage = Stage { _ in [entry("Clock", role: "StaticText", at: 1, y: 800)] }
        let result = await stage.observe(baseline: home, settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.emptied == true)
        #expect(!result.observation.aliasesUsable)
        #expect(result.settled == nil)
        #expect(result.observation.seconds >= 3.0)
        #expect(result.observation.text.contains("it may still be loading"))
        #expect(result.observation.text.contains("Your earlier @N may no longer be right"))
    }

    @Test("two empty screens in a row are both watched, and the screen after them is the result")
    func twoEmptyScreens() async {
        let home = [entry("Maps", at: 1), entry("Photos", at: 2, y: 50), entry("News", at: 3, y: 150), entry("Settings", at: 4, y: 100), entry("Clock", role: "StaticText", at: 5, y: 800)]
        let bar = [entry("Clock", role: "StaticText", at: 1, y: 800)]
        let stage = Stage { time in
            if time < 1.0 { return Array(home.suffix(2)) }
            if time < 2.3 { return bar }
            return bar + [entry("General", at: 2, y: 300)]
        }
        let result = await stage.observe(baseline: home, settings: ActionSettle.Settings(quiet: 0.3, timeout: 4))
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.added == 1 && result.observation.removed == 4)
        #expect(result.observation.emptied == nil)
        #expect(result.observation.aliasesUsable)
    }

    @Test("no read starts after the limit while an empty screen is watched")
    func emptyScreenReadsStopAtTheLimit() async {
        let home = [entry("Maps", at: 1), entry("Photos", at: 2, y: 50), entry("Settings", at: 3, y: 100), entry("Clock", role: "StaticText", at: 4, y: 800)]
        var lastRead: TimeInterval = 0
        let stage = Stage { time in
            lastRead = time
            return [entry("Clock", role: "StaticText", at: 1, y: 800)]
        }
        let result = await stage.observe(baseline: home, settings: quick)
        #expect(result.observation.emptied == true)
        #expect(lastRead < 3.0)
    }

    @Test("exactly half of the read gone is a settled change at once, more than half is watched")
    func emptyScreenBoundary() async {
        let before = [entry("Title", role: "Heading", at: 1), entry("Row", at: 2, y: 50), entry("Cancel", at: 3, y: 400), entry("OK", at: 4, y: 450)]
        let half = await Stage { _ in Array(before.prefix(2)) }.observe(baseline: before, settings: quick)
        #expect(half.observation.aliasesUsable && half.observation.emptied == nil)
        #expect(half.observation.seconds < 1.0)
        let more = await Stage { _ in Array(before.prefix(1)) }.observe(baseline: before, settings: quick)
        #expect(!more.observation.aliasesUsable && more.observation.emptied == true)
    }

    @Test("a few elements that went away, as a closed popup, are a settled change at once")
    func closedPopup() async {
        let before = [entry("Title", role: "Heading", at: 1), entry("Row", at: 2, y: 50), entry("Other", at: 3, y: 100), entry("OK", at: 4, y: 400)]
        let stage = Stage { _ in Array(before.dropLast()) }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.removed == 1)
        #expect(result.observation.aliasesUsable)
        #expect(result.observation.seconds < 1.0)
    }

    @Test("without an earlier read there is nothing to compare, and that is said")
    func noBaseline() async {
        let stage = Stage { _ in [entry("Save", at: 1)] }
        let result = await stage.observe(baseline: nil, settings: quick)
        #expect(result.observation.outcome == .noBaseline)
        #expect(result.settled == nil)
        #expect(result.observation.text.contains("no earlier read to compare with"))
        #expect(!result.observation.text.contains("no change"))
    }

    @Test("a failed read after the action is a result, read once, and says not to resend")
    func readFails() async {
        let stage = Stage { _ in [] }
        stage.failReads = true
        let result = await stage.observe(baseline: [entry("Save", at: 1)], settings: quick)
        #expect(result.observation.outcome == .unknown)
        #expect(stage.reads == 1)
        #expect(result.observation.readError == "bridge closed")
        #expect(result.observation.text.contains("Do not send the action again"))
        #expect(!result.observation.text.contains("Nothing was sent"))
    }

    @Test("after text entry only counts come back: no typed text, no echo, no numbers")
    func withholdsText() async {
        let secret = "MARKER-5f3a-secret"
        let before = [entry("Password", role: "TextField", at: 1, value: "")]
        let stage = Stage { _ in
            [entry("Password", role: "TextField", at: 1, value: secret), entry("Echo \(secret)", role: "StaticText", at: 2, y: 100)]
        }
        var settings = quick
        settings.withholdText = true
        let result = await stage.observe(baseline: before, settings: settings)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.added == 1 && result.observation.changed == 1)
        #expect(result.observation.lines.isEmpty)
        #expect(!result.observation.aliasesUsable)
        #expect(result.settled == nil)
        #expect(!result.observation.text.contains(secret))
        let json = String(decoding: try! JSONEncoder().encode(result.observation), as: UTF8.self)
        #expect(!json.contains(secret))
    }

    @Test("when the lines are cut the numbers are not offered")
    func cutLines() async {
        let stage = Stage { _ in (0..<40).map { entry("Row \($0)", at: $0 + 1, y: $0 * 40) } }
        let result = await stage.observe(baseline: [entry("Old", role: "StaticText", at: 1, y: 9000)], settings: quick)
        #expect(result.observation.lines.count == 31)
        #expect(!result.observation.aliasesUsable)
        #expect(result.settled == nil)
    }

    // MARK: - The second look after a quiet screen

    @Test("a read that fails after a first quiet screen is unknown, not no change")
    func secondLookFails() async {
        let screen = [entry("Save", at: 1)]
        let stage = Stage { _ in screen }
        stage.failFrom = 0.9
        let result = await stage.observe(baseline: screen, settings: quick)
        #expect(result.observation.outcome == .unknown)
        #expect(result.settled == nil)
        #expect(result.observation.reads == stage.reads)
    }

    @Test("a screen that first moves when the time is over is not settled")
    func movesAtTheDeadline() async {
        let before = [entry("Submit", at: 1)]
        let stage = Stage { $0 < 0.9 ? before : [entry("Done", at: 1)] }
        // The idle time ends where the limit does.
        let result = await stage.observe(baseline: before, settings: ActionSettle.Settings(quiet: 0.3, timeout: 1, idle: 1))
        #expect(result.observation.outcome == .notSettled)
        #expect(!result.observation.aliasesUsable)
        #expect(result.settled == nil)
    }

    @Test("every read is counted, over both rounds of watching")
    func readsAreCounted() async {
        let before = [entry("Submit", at: 1)]
        let late = Stage { $0 < 0.8 ? before : before + [entry("Thanks", role: "StaticText", at: 2, y: 100)] }
        let settledLate = await late.observe(baseline: before, settings: quick)
        #expect(settledLate.observation.outcome == .changed)
        #expect(settledLate.observation.reads == late.reads)

        let moving = Stage { [entry("Tick \(Int($0 * 10))", at: 1)] }
        let never = await moving.observe(baseline: [entry("Tick", at: 1)], settings: quick)
        #expect(never.observation.reads == moving.reads)

        let quiet = Stage { _ in before }
        let same = await quiet.observe(baseline: before, settings: quick)
        #expect(same.observation.reads == quiet.reads)
    }

    // MARK: - Numbers that are not offered

    @Test("without usable numbers no new @N is printed, in the text and in JSON")
    func noNumbersWithoutATable() async throws {
        let moving = Stage { [entry("Tick \(Int($0 * 10))", at: 1), entry("New", at: 2, y: 100)] }
        let result = await moving.observe(baseline: [entry("Tick", at: 1), entry("Old", at: 2, y: 200)], settings: quick)
        #expect(result.observation.outcome == .notSettled)
        let json = String(decoding: try JSONEncoder().encode(result.observation), as: UTF8.self)
        for text in [result.observation.text, json] {
            #expect(!text.contains("~ @") && !text.contains("+ @"), "\(text)")
        }
        // The old number of a removed element is the only name for it.
        #expect(result.observation.lines.contains { $0.hasPrefix("- was @2") })
        #expect(result.observation.renumbered.isEmpty)

        // Cut at the limit: the numbers are not offered either.
        let many = Stage { _ in (1...5).map { entry("Row \($0)", at: $0, y: $0 * 50) } }
        let cut = await many.observe(baseline: [], settings: ActionSettle.Settings(quiet: 0.3, lineLimit: 2))
        #expect(!cut.observation.aliasesUsable)
        #expect(!cut.observation.lines.contains { $0.contains("+ @") })
    }

    // MARK: - The baseline and the alias table

    private func temporaryHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("settle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    private func payload(_ entries: [Outline.Entry], app: String) -> OutlineCache.Payload {
        let outline = Outline(text: "", entries: entries, lists: [], screen: Outline.Frame(x: 0, y: 0, width: 400, height: 800), appLabel: app)
        return OutlineCache.makePayload(outline: outline, udid: "u", appPackage: app)
    }

    @Test("without a cache there is no baseline")
    func noCache() throws {
        let baseline = ActionSettle.Baseline.read(udid: "u", home: try temporaryHome())
        #expect(baseline.items == nil && baseline.snapshotId == nil)
    }

    @Test("a settled read becomes the alias table and both reads are named")
    func settledReadIsWritten() async throws {
        let home = try temporaryHome()
        let before = [entry("Loading", role: "StaticText", at: 1)]
        let old = payload(before, app: "app.one")
        try OutlineCache.writePayload(old, udid: "u", home: home)
        let baseline = ActionSettle.Baseline.read(udid: "u", home: home)

        let after = [entry("Done", at: 1, y: 100)]
        let stage = Stage { _ in after }
        let result = await stage.observe(baseline: before, settings: quick)
        let new = payload(after, app: "app.one")
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: new, udid: "u", home: home)

        #expect(observation.baselineSnapshotId == old.snapshotId)
        #expect(observation.snapshotId == new.snapshotId)
        #expect(observation.aliasesUsable)
        #expect(try OutlineCache.read(udid: "u", home: home).snapshotId == new.snapshotId)
    }

    @Test("another app in front: the table stays and the numbers are not offered")
    func anotherApp() async throws {
        let home = try temporaryHome()
        let before = [entry("Open", at: 1)]
        let old = payload(before, app: "app.one")
        try OutlineCache.writePayload(old, udid: "u", home: home)
        let baseline = ActionSettle.Baseline.read(udid: "u", home: home)

        let after = [entry("Other", at: 1)]
        let stage = Stage { _ in after }
        let result = await stage.observe(baseline: before, settings: quick)
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: payload(after, app: "app.two"), udid: "u", home: home)

        #expect(observation.appChange == "app.one -> app.two")
        #expect(!observation.aliasesUsable)
        #expect(observation.lines == ["~ Button  \"Other\"  \"Open\" -> \"Other\""])
        #expect(observation.renumbered.isEmpty)
        #expect(observation.snapshotId == nil)
        #expect(try OutlineCache.read(udid: "u", home: home).snapshotId == old.snapshotId)
    }

    @Test("a screen that did not settle does not replace the table")
    func notSettledKeepsTheTable() async throws {
        let home = try temporaryHome()
        let before = [entry("Open", at: 1)]
        let old = payload(before, app: "app.one")
        try OutlineCache.writePayload(old, udid: "u", home: home)
        let baseline = ActionSettle.Baseline.read(udid: "u", home: home)

        let stage = Stage { time in [entry("Frame \(Int(time * 10))", at: 1)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .notSettled)
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: payload(before, app: "app.one"), udid: "u", home: home)
        #expect(observation.snapshotId == nil)
        #expect(try OutlineCache.read(udid: "u", home: home).snapshotId == old.snapshotId)
    }
}
