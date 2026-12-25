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
    /// For each read of a screen with elements that only a deep read finds: whether it was one.
    var deepReads: [Bool] = []
    /// The numbers of the deep reads that do not succeed, counted from 1.
    var failedDeepReads: ClosedRange<Int>?

    init(screen: @escaping (TimeInterval) -> [Outline.Entry]) { self.screen = screen }

    func observe(baseline: [Outline.Entry]?, highest: Int? = nil, settings: ActionSettle.Settings) async -> ActionSettle.Result {
        await ActionSettle.observe(
            baseline: baseline?.map(OutlineDiff.Item.init),
            highest: highest,
            settings: settings,
            now: { self.time },
            sleep: { self.time += $0 },
            fetch: { complete in
                self.reads += 1
                if self.failReads || self.failFrom.map({ self.time >= $0 }) == true { throw ReadFailed() }
                let entries = self.screen(self.time)
                self.time += 0.1
                guard entries.contains(where: { $0.deep == true }) else {
                    return WaitSnapshot(appLabel: "Fixture", entries: entries)
                }
                self.deepReads.append(complete)
                self.time += complete ? 0.3 : 0
                let complete = complete && self.failedDeepReads?.contains(self.deepReads.count { $0 }) != true
                return WaitSnapshot(
                    appLabel: "Fixture", entries: complete ? entries : entries.filter { $0.deep != true },
                    comparesDeepElements: false, isPartial: !complete)
            }
        )
    }
}

/// A launch: `apps` has the app in front at a time, and `screen` shows what it has.
private struct Launch {
    let stage: Stage
    let wait: LaunchedAppWait

    init(isRunning: @escaping () -> Bool = { true }, front app: @escaping (TimeInterval) -> String) {
        stage = Stage { app($0) == "home" ? Self.home : [entry(app($0), at: 1, y: 300)] }
        wait = LaunchedAppWait(isRunning: isRunning)
        self.app = app
    }
    private let app: (TimeInterval) -> String
    static let home = [entry("Files", at: 1), entry("Maps", at: 2, y: 100)]

    func observe() async -> ActionSettle.Result {
        var settings = quick
        settings.wholeScreen = true
        return await ActionSettle.observe(
            baseline: Self.home.map(OutlineDiff.Item.init), settings: settings,
            now: { stage.time - wait.waited }, sleep: { stage.time += $0 },
            fetch: { _ in
                try await wait.read(now: { stage.time }, sleep: { stage.time += $0 }) {
                    stage.reads += 1
                    let app = app(stage.time), entries = stage.screen(stage.time)
                    stage.time += 0.1
                    return .init(screen: WaitSnapshot(appLabel: app, entries: entries), front: app, isLaunchedApp: app == "new", isSystemAlert: app == "alert")
                }
            })
    }
}

private func entry(_ label: String, role: String = "Button", at: Int, y: Int = 0, value: String? = nil, deep: Bool? = nil) -> Outline.Entry {
    Outline.Entry(
        aliases: Outline.Aliases(at: at), role: role, label: label,
        frame: Outline.Frame(x: 0, y: y, width: 100, height: 40),
        region: Outline.Region(kind: "content"), states: [], value: value, deep: deep
    )
}

private let quick = ActionSettle.Settings(quiet: 0.3, timeout: 3)

@Suite("ActionSettle")
struct ActionSettleTests {
    private func checkWaitAdvice(_ text: String) {
        #expect(!text.contains("`sim-use wait`"))
        #expect(text.contains("`sim-use wait --label '<expected label>' --device <id> && sim-use ui --device <id>`"))
        #expect(text.contains("only on the old page"))
        #expect(text.contains("`sim-use wait --label '<old label>' --absent --device <id> && sim-use ui --device <id>`"))
    }

    @Test("a new screen is reported as changed, with lines and usable numbers")
    func changed() async {
        let before = [entry("Loading", role: "StaticText", at: 1), entry("Back", at: 2, y: 800)]
        let stage = Stage { _ in [entry("Done", at: 1, y: 100), entry("Back", at: 2, y: 800)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.added == 1 && result.observation.removed == 1)
        // The new element gets a number above those of the last read.
        #expect(result.observation.lines == ["+ @3  Button  \"Done\"  (0,100 100x40)", "- was @1  StaticText  \"Loading\""])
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
        checkWaitAdvice(result.observation.text)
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

    @Test("the same elements under other numbers of the read are no change")
    func otherNumbersOnly() async {
        let before = [entry("Save", at: 1), entry("Delete", at: 2, y: 50)]
        let stage = Stage { _ in [entry("Save", at: 2), entry("Delete", at: 3, y: 50)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .noChange)
    }

    @Test("an element that came in above the others: they keep their numbers and it gets a new one")
    func numbersStay() async {
        let before = [entry("Save", at: 1), entry("Delete", at: 2, y: 50)]
        let stage = Stage { _ in [entry("Banner", role: "StaticText", at: 1, y: 900), entry("Save", at: 2), entry("Delete", at: 3, y: 50)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.lines == ["+ @3  StaticText  \"Banner\"  (0,900 100x40)"])
        #expect(result.numbers == [1: 3, 2: 1, 3: 2])
        #expect(result.observation.text.contains("Your earlier @N still name the same elements"))
    }

    @Test("a number that went away is not given to a new element")
    func numbersAreNotReused() async {
        let before = [entry("Save", at: 1), entry("Delete", at: 2, y: 50), entry("Share", at: 3, y: 100)]
        let stage = Stage { _ in [entry("Save", at: 1), entry("Share", at: 2, y: 100), entry("Print", at: 3, y: 150)] }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(result.numbers == [1: 1, 2: 3, 3: 4])
        #expect(result.observation.lines == ["+ @4  Button  \"Print\"  (0,150 100x40)", "- was @2  Button  \"Delete\""])
    }

    @Test("a screen that keeps changing is not settled and gives no numbers")
    func notSettled() async {
        let stage = Stage { [entry("Tick \(Int($0 * 10))", at: 1)] }
        let result = await stage.observe(baseline: [entry("Tick", at: 1)], settings: quick)
        #expect(result.observation.outcome == .notSettled)
        checkWaitAdvice(result.observation.text)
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
        checkWaitAdvice(result.observation.text)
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

    @Test("a screen at rest gets one deep read, which is also the check that it rests")
    func deepReadAtRest() async {
        let before = [entry("Save", at: 1), entry("Day", at: 2, y: 50, deep: true), entry("Week", at: 3, y: 100, deep: true)]
        let after = [entry("Saved", at: 1), before[1], entry("Month", at: 3, y: 100, deep: true)]
        let stage = Stage { _ in after }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(stage.deepReads == [false, true])
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.lines.contains { $0.contains("Month") })
        #expect(!result.observation.lines.contains { $0.contains("Day") })
        #expect(result.settled?.entries.count == 3)

        let same = Stage { _ in before }
        #expect(await same.observe(baseline: before, settings: quick).observation.outcome == .noChange)
    }

    @Test("a screen that moves gets normal reads until it rests, and its last read is a deep one")
    func deepReadAfterMovement() async {
        let button = entry("Day", at: 2, y: 500, deep: true)
        let stage = Stage { time in [entry("Card", at: 1, y: Int(min(time, 1.2) * 100)), button] }
        let result = await stage.observe(baseline: [entry("Card", at: 1), button], settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.changed == 1 && result.observation.removed == 0)
        #expect(result.settled?.entries.map(\.label) == ["Card", "Day"])
        #expect(stage.deepReads.count { $0 } == 2)
        #expect(stage.deepReads.last == true)
    }

    @Test("without a deep read at rest, its elements do not count as gone")
    func partialReadOfMovingScreen() async {
        let before = [entry("Card", at: 1)] + (2...4).map { entry("Day \($0)", at: $0, y: 50 * $0, deep: true) }
        let stage = Stage { time in [entry("Card", at: 1, y: Int(time * 100))] + before.dropFirst() }
        let result = await stage.observe(baseline: before, settings: quick)
        #expect(stage.deepReads.last == false)
        #expect(result.observation.outcome == .notSettled)
        #expect(result.observation.removed == 0)
    }

    @Test("the look after the idle time does not count as at rest when its deep read did not succeed")
    func partialReadAfterIdle() async {
        let screen = [entry("Save", at: 1), entry("Open", at: 2, y: 50), entry("Day", at: 3, y: 100, deep: true)]
        let back = Stage { _ in screen }
        back.failedDeepReads = 2...2
        let recovered = await back.observe(baseline: screen, settings: quick)
        #expect(back.deepReads.count { $0 } > 2)
        #expect(recovered.observation.outcome == .noChange && recovered.observation.aliasesUsable)
        #expect(recovered.settled?.entries.count == 3)

        let never = Stage { _ in screen }
        never.failedDeepReads = 2...99
        let timedOut = await never.observe(baseline: screen, settings: quick)
        #expect(timedOut.observation.outcome == .notSettled && !timedOut.observation.aliasesUsable)
        #expect(timedOut.settled == nil && timedOut.observation.removed == 0)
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

    @Test("more changes than the limit: no lines, and every number is above those of the last read")
    func wholeScreen() async {
        let stage = Stage { _ in (0..<40).map { entry("Row \($0)", at: $0 + 1, y: $0 * 40) } }
        let result = await stage.observe(baseline: [entry("Old", role: "StaticText", at: 1, y: 9000)], settings: quick)
        #expect(result.observation.outcome == .changed)
        #expect(result.observation.added == 40 && result.observation.removed == 1)
        #expect(result.observation.lines.isEmpty)
        #expect(result.observation.aliasesUsable)
        #expect(result.whole)
        #expect(result.numbers?.values.min() == 2 && result.numbers?.count == 40)
        #expect(result.settled?.entries.count == 40)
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
        // A screen on its way to another one has no lines, only the counts.
        #expect(result.observation.lines.isEmpty)
        #expect(result.observation.text.contains("so far)"))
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

    @Test("Home reminders use the last stable read even when the command publishes no aliases")
    func homeWithoutAliases() async throws {
        let home = try temporaryHome()
        let front = payload(Launch.home, app: "com.apple.springboard")
        let context = ProcessReminder()
        let exit = ProcessEvent(kind: .disappeared, bundleId: "app.one", pid: 11, confidence: .high)
        let pending = ProcessAdvisory(events: [], pending: [exit])
        func showsReminder(_ result: ActionSettle.Result) -> Bool {
            let observation = ProcessReminder.$current.withValue(context) {
                ActionSettle.conclude(result, baseline: .read(udid: "u", home: home), payload: front,
                                      screen: "SCREEN", udid: "u", home: home)
            }
            #expect(!observation.aliasesUsable && observation.screen == nil)
            return !context.visible(pending, result: observation, homePackage: { nil }).isEmpty
        }

        let stage = Stage { _ in Launch.home }
        let first = await stage.observe(baseline: nil, settings: quick)
        #expect(first.observation.outcome == .noBaseline)
        #expect(showsReminder(first))

        let before = [entry("Type", at: 1)]
        try OutlineCache.writePayload(payload(before, app: "app.two"), udid: "u", home: home)
        var settings = quick
        settings.withholdText = true
        let withheld = await stage.observe(baseline: before, settings: settings)
        #expect(withheld.observation.textWithheld)
        #expect(showsReminder(withheld))

        // The last successful payload can outlive a failed or incomplete read.
        stage.failReads = true
        let failed = await stage.observe(baseline: before, settings: quick)
        #expect(failed.observation.outcome == .unknown)
        #expect(!showsReminder(failed))
        let moving = Stage { time in [entry("Frame \(time)", at: 1)] }
        let timeout = await moving.observe(baseline: before, settings: quick)
        #expect(timeout.observation.outcome == .notSettled)
        #expect(!showsReminder(timeout))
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
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: new, screen: "SCREEN", udid: "u", home: home)

        #expect(observation.baselineSnapshotId == old.snapshotId)
        #expect(observation.snapshotId == new.snapshotId)
        #expect(observation.aliasesUsable)
        #expect(observation.screen == nil)
        let table = try OutlineCache.read(udid: "u", home: home)
        #expect(table.snapshotId == new.snapshotId)
        // The table has the number that was printed, not the one of the read.
        #expect(observation.lines.first == "+ @2  Button  \"Done\"  (0,100 100x40)")
        #expect(table.entries.map(\.aliases.at) == [2])
    }

    @Test("a number that went away is not given again by a later action")
    func numbersAreNotReusedAcrossActions() async throws {
        let home = try temporaryHome()
        let first = [entry("A", at: 1), entry("B", at: 2, y: 50)]
        try OutlineCache.writePayload(payload(first, app: "app.one"), udid: "u", home: home)

        // The first action removes B, which had the highest number.
        var baseline = ActionSettle.Baseline.read(udid: "u", home: home)
        let second = [entry("A", at: 1)]
        var result = await Stage { _ in second }.observe(baseline: first, highest: baseline.highest, settings: quick)
        _ = ActionSettle.conclude(result, baseline: baseline, payload: payload(second, app: "app.one"), screen: "S", udid: "u", home: home)
        #expect(try OutlineCache.read(udid: "u", home: home).highestNumber == 2)

        // The second one adds Delete: it must not become @2.
        baseline = ActionSettle.Baseline.read(udid: "u", home: home)
        #expect(baseline.highest == 2)
        let third = [entry("A", at: 1), entry("Delete", at: 2, y: 300)]
        result = await Stage { _ in third }.observe(baseline: second, highest: baseline.highest, settings: quick)
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: payload(third, app: "app.one"), screen: "S", udid: "u", home: home)
        #expect(observation.lines == ["+ @3  Button  \"Delete\"  (0,300 100x40)"])
        let table = try OutlineCache.read(udid: "u", home: home)
        #expect(table.entries.map(\.aliases.at) == [1, 3])
        #expect(table.highestNumber == 3)

        // Another app in front does not start the numbers again either.
        baseline = ActionSettle.Baseline.read(udid: "u", home: home)
        let other = [entry("Other", at: 1)]
        result = await Stage { _ in other }.observe(baseline: third, highest: baseline.highest, settings: quick)
        _ = ActionSettle.conclude(result, baseline: baseline, payload: payload(other, app: "app.two"), screen: "S", udid: "u", home: home)
        #expect(try OutlineCache.read(udid: "u", home: home).entries.map(\.aliases.at) == [4])
    }

    @Test("a launch gives the whole screen without an earlier read, and with one that is the same")
    func launchGivesWholeScreen() async throws {
        let home = try temporaryHome()
        var launch = quick
        launch.wholeScreen = true
        let screen = [entry("Hello", at: 1), entry("Next", at: 2, y: 50)]
        let text = "App: Fixture\n  @1  Button  \"Hello\"\n  @2  Button  \"Next\""

        var baseline = ActionSettle.Baseline.read(udid: "u", home: home)
        #expect(baseline.items == nil)
        var result = await Stage { _ in screen }.observe(baseline: nil, highest: baseline.highest, settings: launch)
        var observation = ActionSettle.conclude(result, baseline: baseline, payload: payload(screen, app: "app.one"), screen: text, udid: "u", home: home)
        #expect(observation.outcome == .noBaseline)
        #expect(observation.added == 0)
        #expect(observation.screen == text)
        #expect(observation.aliasesUsable)
        #expect(!observation.text.contains("sim-use ui") && !observation.text.contains("last read"))
        #expect(try OutlineCache.read(udid: "u", home: home).entries.map(\.aliases.at) == [1, 2])

        baseline = ActionSettle.Baseline.read(udid: "u", home: home)
        result = await Stage { _ in screen }.observe(baseline: screen, highest: baseline.highest, settings: launch)
        observation = ActionSettle.conclude(result, baseline: baseline, payload: payload(screen, app: "app.one"), screen: text, udid: "u", home: home)
        #expect(observation.outcome == .noChange)
        #expect(observation.screen == text)
        #expect(!observation.text.contains("sim-use wait"))
    }

    @Test("a launch whose screen does not come to rest gives no numbers")
    func launchNotSettled() async {
        var launch = quick
        launch.wholeScreen = true
        let stage = Stage { time in [entry("Frame \(Int(time * 10))", at: 1)] }
        let result = await stage.observe(baseline: nil, settings: launch)
        #expect(result.observation.outcome == .notSettled)
        #expect(!result.observation.aliasesUsable)
        #expect(result.settled == nil)
    }

    @Test("a button with another identifier at the place of an old one does not get its number")
    func otherButtonAtTheSamePlace() async throws {
        func button(_ label: String, id: String, at: Int) -> Outline.Entry {
            Outline.Entry(
                aliases: Outline.Aliases(at: at), role: "Button", label: label,
                frame: Outline.Frame(x: 0, y: 50, width: 100, height: 40),
                region: Outline.Region(kind: "content"), states: [], uniqueId: id
            )
        }
        let home = try temporaryHome()
        let before = [entry("Title", role: "Heading", at: 1), button("Save", id: "save", at: 2)]
        try OutlineCache.writePayload(payload(before, app: "app.one"), udid: "u", home: home)
        let baseline = ActionSettle.Baseline.read(udid: "u", home: home)
        let after = [entry("Title", role: "Heading", at: 1), button("Delete", id: "delete", at: 2)]
        let result = await Stage { _ in after }.observe(baseline: before, highest: baseline.highest, settings: quick)
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: payload(after, app: "app.one"), screen: "S", udid: "u", home: home)
        #expect(observation.lines == ["+ @3  Button  \"Delete\"  (0,50 100x40)  #delete", "- was @2  Button  \"Save\""])
        #expect(try OutlineCache.read(udid: "u", home: home).entries.map(\.aliases.at) == [1, 3])
    }

    @Test("the app before a launch rests in front for some seconds, and its screen is not the first one of the launch")
    func launchWaitsForItsApp() async {
        let launch = Launch { $0 < 5 ? "home" : "new" }
        let result = await launch.observe()
        #expect(result.settled?.entries.map(\.label) == ["new"])
        #expect(launch.wait.otherApp == nil)
        // The wait for the app does not use up the time to come to rest.
        #expect(launch.wait.skippedReads == launch.stage.reads - result.observation.reads)
        #expect(launch.wait.waited >= 4 && result.observation.outcome == .changed)
    }

    @Test("an app that is in front at once costs no read more")
    func launchInFront() async {
        let launch = Launch { _ in "new" }
        _ = await launch.observe()
        let plain = Stage { _ in [entry("new", at: 1, y: 300)] }
        _ = await plain.observe(baseline: Launch.home, settings: quick)
        #expect(launch.stage.reads == plain.reads)
        #expect(launch.wait.waited == 0)
    }

    @Test("an alert that comes after the app does not count as another app in front")
    func launchThenAlert() async {
        let launch = Launch { $0 < 0.3 ? "new" : "alert" }
        _ = await launch.observe()
        #expect(launch.wait.otherApp == nil)
    }

    @Test("an app that opens a screen of another app is not named as the app in front, until it is back")
    func launchThenOtherApp() async {
        let away = Launch { $0 < 0.3 ? "new" : "sign-in" }
        _ = await away.observe()
        #expect(away.wait.otherApp == "sign-in")

        let back = Launch { $0 < 0.3 || $0 > 0.6 ? "new" : "sign-in" }
        let result = await back.observe()
        #expect(back.wait.otherApp == nil)
        #expect(result.settled?.entries.map(\.label) == ["new"])
    }

    @Test("an alert before the app ends the wait, and it is named as the app in front")
    func launchBehindAlert() async {
        let launch = Launch { $0 < 1 ? "home" : "alert" }
        let result = await launch.observe()
        #expect(launch.wait.otherApp == "alert")
        #expect(launch.stage.time < 3)
        #expect(result.settled?.entries.map(\.label) == ["alert"])
    }

    @Test("an app that never comes to the front ends at the limit, and the output does not say that the screen settled")
    func launchNotInFront() async {
        let launch = Launch { _ in "home" }
        let result = await launch.observe()
        #expect(launch.wait.otherApp == "home")
        #expect(launch.stage.time < LaunchedAppWait.defaultLimit + 3)
        let text = AppControl.LaunchResult(
            appId: "new", pid: 7, start: .launched, settle: result.observation, otherAppInFront: launch.wait.otherApp).output.stdout
        #expect(text.contains("home is in front"))
        #expect(!text.contains("settled") && !text.contains("✓"))
    }

    @Test("an app that exits ends the wait")
    func launchExited() async {
        let launch = Launch(isRunning: { false }) { _ in "home" }
        _ = await launch.observe()
        #expect(launch.stage.time < 2)
    }

    @Test("another app in front: its whole screen is given, with the numbers of the read")
    func anotherApp() async throws {
        let home = try temporaryHome()
        let before = [entry("Open", at: 1)]
        let old = payload(before, app: "app.one")
        try OutlineCache.writePayload(old, udid: "u", home: home)
        let baseline = ActionSettle.Baseline.read(udid: "u", home: home)

        let after = [entry("Other", at: 1)]
        let stage = Stage { _ in after }
        let result = await stage.observe(baseline: before, settings: quick)
        let new = payload(after, app: "app.two")
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: new, screen: "  @1  Button  \"Other\"", udid: "u", home: home)

        #expect(observation.appChange == "app.one -> app.two")
        #expect(observation.aliasesUsable)
        #expect(observation.lines.isEmpty)
        // Counted on from the last read: the old @1 names nothing now.
        #expect(observation.screen == "  @2  Button  \"Other\"")
        #expect(observation.snapshotId == new.snapshotId)
        #expect(try OutlineCache.read(udid: "u", home: home).entries.map(\.aliases.at) == [2])
        #expect(observation.text.contains("Another app is in front now (app.one -> app.two)."))
        #expect(observation.text.contains("Every @N above is new"))

        // The same outline in another app keeps the advice, although the screen is given.
        let same = await Stage { _ in before }.observe(baseline: before, settings: quick)
        let unchanged = ActionSettle.conclude(same, baseline: baseline, payload: payload(before, app: "app.two"), screen: "S", udid: "u", home: home)
        #expect(unchanged.outcome == .noChange && unchanged.text.contains("This does not prove that the action had no effect."))
    }

    @Test("more changes than the limit: the text is the new screen, and nothing of the old one")
    func wholeScreenText() async throws {
        let home = try temporaryHome()
        let before = [entry("Old", role: "StaticText", at: 1, y: 9000)]
        try OutlineCache.writePayload(payload(before, app: "app.one"), udid: "u", home: home)
        let baseline = ActionSettle.Baseline.read(udid: "u", home: home)
        let after = (0..<40).map { entry("Row \($0)", at: $0 + 1, y: $0 * 40) }
        let result = await Stage { _ in after }.observe(baseline: before, settings: quick)
        let new = payload(after, app: "app.one")

        let screen = "App: Fixture\n  @1  Button  \"Row 0\"\n    @2 #1  Button  \"mail @1 now\"\n"
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: new, screen: screen, udid: "u", home: home)
        #expect(observation.text.contains("sent, changed: +40 -1 compared with your last read"))
        // The numbers go on after the @1 of the last read; a @N in a label stays.
        #expect(observation.text.contains("The screen now:\nApp: Fixture\n  @2  Button  \"Row 0\"\n    @3 #1  Button  \"mail @1 now\"\nYour earlier @N still name the same elements"))
        #expect(!observation.text.contains("was @1"))
        #expect(try OutlineCache.read(udid: "u", home: home).entries.map(\.aliases.at) == Array(2...41))

        // Without the text of the screen there is nothing to give: no numbers, and the table stays.
        let other = try temporaryHome()
        try OutlineCache.writePayload(payload(before, app: "app.one"), udid: "u", home: other)
        let bare = ActionSettle.conclude(result, baseline: baseline, payload: new, screen: nil, udid: "u", home: other)
        #expect(!bare.aliasesUsable && bare.screen == nil)
        #expect(try OutlineCache.read(udid: "u", home: other).entries.count == 1)
    }

    @Test("a list that was scrolled: the rows that stay keep their @N in the whole screen, an element at an old place does not")
    func wholeScreenKeepsWhatStays() async {
        let before = (0..<30).map { entry("Row \($0)", at: $0 + 1, y: $0 * 40) } + [entry("Title", role: "Heading", at: 31, y: 5000)]
        // Scrolled by 25 rows: 5 rows stay at a new place, 25 are new, and
        // the heading gave its place to another one.
        let after = (25..<55).map { entry("Row \($0)", at: $0 - 24, y: ($0 - 25) * 40) } + [entry("Other", role: "Heading", at: 31, y: 5000)]
        let result = await Stage { _ in after }.observe(baseline: before, settings: quick)
        #expect(result.whole)
        // Row 25 was @26 and is the first element of the new read.
        #expect(result.numbers?[1] == 26)
        #expect(result.numbers?[5] == 30)
        // The first new row is counted on from @31, the last number of the last read.
        #expect(result.numbers?[6] == 32)
        // Same role and place, another text: on a new screen that is not the old element.
        #expect(result.numbers?[31] == 57)
    }

    @Test("a row that came into a list: @N stay, #N follow the screen, and that is said")
    func rowsFollowTheScreen() async throws {
        func row(_ label: String, at: Int, index: Int, y: Int) -> Outline.Entry {
            Outline.Entry(
                aliases: Outline.Aliases(at: at, list: Outline.ListAlias(scope: 1, index: index)), role: "Button", label: label,
                frame: Outline.Frame(x: 0, y: y, width: 100, height: 40),
                region: Outline.Region(kind: "content"), states: [], value: nil
            )
        }
        let home = try temporaryHome()
        let before = [row("Milk", at: 1, index: 1, y: 0), row("Eggs", at: 2, index: 2, y: 50)]
        try OutlineCache.writePayload(payload(before, app: "app.one"), udid: "u", home: home)
        let baseline = ActionSettle.Baseline.read(udid: "u", home: home)
        let after = [row("Bread", at: 1, index: 1, y: 0), row("Milk", at: 2, index: 2, y: 50), row("Eggs", at: 3, index: 3, y: 100)]
        let result = await Stage { _ in after }.observe(baseline: before, settings: quick)
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: payload(after, app: "app.one"), screen: "S", udid: "u", home: home)

        #expect(observation.lines.contains("+ @3 #1  Button  \"Bread\"  (0,0 100x40)"))
        #expect(observation.lines.contains { $0.hasPrefix("~ @1 #2  Button  \"Milk\"  moved") })
        #expect(observation.rowsRenumbered == true)
        #expect(observation.text.contains("The rows of a list changed"))
        let table = try OutlineCache.read(udid: "u", home: home)
        #expect(table.entries.map(\.aliases.at) == [3, 1, 2])
        #expect(table.entries.map { $0.aliases.list?.index } == [1, 2, 3])

        // A change beside the list leaves #N alone, and nothing is said about them.
        let renamed = [row("Milk", at: 1, index: 1, y: 0), row("Eggs!", at: 2, index: 2, y: 50)]
        let quietRows = await Stage { _ in renamed }.observe(baseline: before, settings: quick)
        let same = ActionSettle.conclude(quietRows, baseline: baseline, payload: payload(renamed, app: "app.one"), screen: "S", udid: "u", home: home)
        #expect(same.rowsRenumbered == nil)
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
        let observation = ActionSettle.conclude(result, baseline: baseline, payload: payload(before, app: "app.one"), screen: "SCREEN", udid: "u", home: home)
        #expect(observation.snapshotId == nil)
        #expect(try OutlineCache.read(udid: "u", home: home).snapshotId == old.snapshotId)
    }
}
