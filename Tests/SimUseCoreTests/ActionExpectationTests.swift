// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import Testing
@testable import SimUseCore

private struct ReadFailed: LocalizedError {
    var errorDescription: String? { "bridge closed" }
}

/// A screen on a clock that only moves when the code under test sleeps or reads.
private final class Stage: @unchecked Sendable {
    var time: TimeInterval = 0
    var failFrom: TimeInterval?
    /// A deep read ends without the deeper tree from this time on.
    var deepFailsFrom: TimeInterval?
    let screen: (TimeInterval) -> [Outline.Entry]

    init(screen: @escaping (TimeInterval) -> [Outline.Entry]) { self.screen = screen }

    /// Checks `before`, then watches the screen from the moment the action was sent.
    func run(
        _ options: String..., before: [Outline.Entry], deepFails: Bool = false
    ) async throws -> (settle: ActionObservation, expect: ExpectationResult) {
        let expectation = try #require(try ExpectOptions.parse(options).expectation)
        let watch = try expectation.begin(before: snapshot(before, complete: true, deepFails: deepFails))
        let result = await ActionSettle.observe(
            baseline: before.map(OutlineDiff.Item.init),
            settings: ActionSettle.Settings(quiet: 0.3, timeout: 3),
            expecting: watch,
            now: { self.time },
            sleep: { self.time += $0 },
            fetch: { complete in
                if let failFrom = self.failFrom, self.time >= failFrom { throw ReadFailed() }
                let entries = self.screen(self.time)
                let deepFails = self.deepFailsFrom.map { self.time >= $0 } ?? false
                self.time += 0.1
                return self.snapshot(entries, complete: complete, deepFails: deepFails)
            }
        )
        return (result.observation, watch.result(result.observation))
    }

    private func snapshot(_ entries: [Outline.Entry], complete: Bool, deepFails: Bool) -> WaitSnapshot {
        let hasDeep = entries.contains { $0.deep == true }
        return WaitSnapshot(
            appLabel: "Fixture", entries: complete && !deepFails ? entries : entries.filter { $0.deep != true },
            comparesDeepElements: false, isPartial: hasDeep && !complete, missesDeepElements: hasDeep && deepFails)
    }
}

private func entry(_ label: String, role: String = "Button", at: Int = 1, y: Int = 0, id: String? = nil, deep: Bool? = nil) -> Outline.Entry {
    Outline.Entry(
        aliases: Outline.Aliases(at: at), role: role, label: label,
        frame: Outline.Frame(x: 0, y: y, width: 100, height: 40),
        region: Outline.Region(kind: "content"), states: [], uniqueId: id, deep: deep
    )
}

@Suite("Expected result of an action")
struct ActionExpectationTests {
    private let button = entry("Place order")
    private let placed = entry("Order placed", role: "StaticText", at: 2, y: 100)

    private func refusal(_ options: String..., before: [Outline.Entry]) throws -> ActionFailure? {
        let expectation = try #require(try ExpectOptions.parse(options).expectation)
        return #expect(throws: ActionFailure.self) {
            _ = try expectation.begin(before: WaitSnapshot(appLabel: "Fixture", entries: before))
        }
    }

    // MARK: - Confirmed

    @Test("an element that appears confirms the action")
    func appears() async throws {
        let stage = Stage { [button, placed] in $0 < 0.4 ? [button] : [button, placed] }
        let (settle, expect) = try await stage.run("--expect", "Order placed", before: [button])
        #expect(expect.failure == nil)
        #expect(expect.appeared?.label == "Order placed")
        #expect(settle.outcome == .changed && settle.aliasesUsable)
        let text = try #require(ActionObservation.text(settle, expect: expect))
        #expect(text.hasPrefix("confirmed: StaticText \"Order placed\" appeared after "))
        #expect(text.contains("\nsent, changed: +1 compared with your last read"))
    }

    @Test("a result after the screen came to rest is still seen")
    func late() async throws {
        let stage = Stage { [button, placed] in $0 < 3.6 ? [button] : [button, placed] }
        let (settle, expect) = try await stage.run("--expect", "Order placed", before: [button])
        #expect(expect.failure == nil)
        #expect((3.6...4.2).contains(try #require(expect.appeared?.after)))
        // The numbers come from the screen with the result.
        #expect(settle.outcome == .changed && settle.added == 1 && settle.aliasesUsable)
    }

    @Test("a message that goes away again confirms the action")
    func toast() async throws {
        let stage = Stage { [button, placed] in (0.3..<0.6).contains($0) ? [button, placed] : [button] }
        let (settle, expect) = try await stage.run("--expect", "Order placed", before: [button])
        #expect(expect.failure == nil)
        #expect(settle.outcome == .noChange)
        let text = try #require(ActionObservation.text(settle, expect: expect))
        #expect(text.contains("sent, no change compared with your last read"))
        #expect(!text.contains("does not prove"))
        #expect(!text.contains("sim-use wait"))
        #expect(stage.time < 3)
    }

    @Test("also a message that comes after the screen came to rest")
    func lateToast() async throws {
        let stage = Stage { [button, placed] in (2.5..<3.0).contains($0) ? [button, placed] : [button] }
        let (_, expect) = try await stage.run("--expect", "Order placed", before: [button])
        #expect(expect.failure == nil)
    }

    @Test("a confirmed result on a screen that does not rest is a success without numbers")
    func moving() async throws {
        let stage = Stage { [placed] time in
            [entry("\(Int(time * 10))", role: "StaticText")] + (time < 0.5 ? [] : [placed])
        }
        let (settle, expect) = try await stage.run("--expect", "Order placed", "--expect-timeout", "30", before: [entry("0", role: "StaticText")])
        #expect(expect.failure == nil)
        #expect(settle.outcome == .notSettled && !settle.aliasesUsable)
        #expect(stage.time < 4)
        let text = try #require(ActionObservation.text(settle, expect: expect))
        #expect(text.contains("run `sim-use ui`"))
        #expect(!text.contains("sim-use wait"))
    }

    @Test("a moving screen does not hold the command for the full timeout after the result came")
    func movingLate() async throws {
        let stage = Stage { [placed] time in
            [entry("\(Int(time * 10))", role: "StaticText")] + (time < 5 ? [] : [placed])
        }
        let (_, expect) = try await stage.run("--expect", "Order placed", "--expect-timeout", "30", before: [entry("0", role: "StaticText")])
        #expect(expect.failure == nil)
        #expect(stage.time < 9)
    }

    @Test("a read that fails after the result was seen does not take the result back")
    func readFailsAfterResult() async throws {
        let stage = Stage { [button, placed] _ in [button, placed] }
        stage.failFrom = 0.2
        let (settle, expect) = try await stage.run("--expect", "Order placed", before: [button])
        #expect(settle.outcome == .unknown)
        #expect(expect.failure == nil)
        let text = try #require(ActionObservation.text(settle, expect: expect))
        #expect(text.contains("The screen could not be read after that (bridge closed). Run `sim-use ui`"))
    }

    // MARK: - A page change

    @Test("an animation that lists both pages is not over before the old page is gone")
    func bothPages() async throws {
        let old = entry("New order"), new = entry("Receipt", at: 2, y: 200)
        let stage = Stage { $0 < 0.3 ? [old] : $0 < 4 ? [old, new] : [new] }
        let (settle, expect) = try await stage.run("--expect-gone", "New order", before: [old])
        #expect(expect.failure == nil)
        #expect(try #require(expect.gone?.after) >= 4)
        #expect(settle.outcome == .changed && settle.added == 1 && settle.removed == 1)
        #expect(try #require(ActionObservation.text(settle, expect: expect)).hasPrefix("confirmed: Button \"New order\" went away after "))
    }

    @Test("an element that goes away and comes back is not gone")
    func comesBack() async throws {
        let old = entry("New order"), other = entry("Loading", at: 2, y: 200)
        let stage = Stage { (0.3..<0.7).contains($0) ? [other] : [old] }
        let (_, expect) = try await stage.run("--expect-gone", "New order", before: [old])
        #expect(try #require(expect.failure).error.contains("the element of --expect-gone \"New order\" did not go away for good"))
        #expect(expect.gone == nil)
    }

    @Test("with both options, both must hold")
    func both() async throws {
        let old = entry("New order"), new = entry("Receipt", at: 2, y: 200)
        let done = try await Stage { $0 < 1.5 ? [old, new] : [new] }
            .run("--expect", "Receipt", "--expect-gone", "New order", before: [old])
        #expect(done.expect.failure == nil)
        #expect(done.expect.lines.count == 2)
        let stuck = try await Stage { _ in [old, new] }
            .run("--expect", "Receipt", "--expect-gone", "New order", before: [old])
        #expect(stuck.expect.appeared != nil)
        #expect(try #require(stuck.expect.failure).error.contains("did not go away for good"))
        #expect(!(try #require(stuck.expect.failure).error.contains("no element matched")))
    }

    // MARK: - Not confirmed

    @Test("a result that does not come is a failure that says the action was sent, and shows what changed")
    func notSeen() async throws {
        let declined = entry("Card declined", role: "StaticText", at: 2, y: 100)
        let stage = Stage { [button] in $0 < 0.3 ? [button] : [button, declined] }
        let (settle, expect) = try await stage.run("--expect", "Order placed", before: [button])
        let failure = try #require(ActionFailure(expect: expect, settle: settle))
        #expect(failure.sent)
        #expect(failure.message.hasPrefix("The action was sent once, but in 5s "))
        #expect(failure.message.hasSuffix("no element matched --expect \"Order placed\"."))
        #expect(try #require(failure.hint).contains("Do not send the action again"))
        #expect((5..<5.5).contains(stage.time))
        // The time at which the screen came to rest, not the end of the search.
        #expect(settle.outcome == .changed && settle.seconds < 1.5 && settle.aliasesUsable)
        let text = try #require(ActionObservation.text(settle, expect: expect))
        #expect(text.hasPrefix("sent, changed: +1"))
        #expect(text.contains("Card declined"))
    }

    @Test("the timeout is the one the caller gives")
    func timeout() async throws {
        let stage = Stage { [button] _ in [button] }
        let (_, expect) = try await stage.run("--expect", "Order placed", "--expect-timeout", "8", before: [button])
        #expect(expect.failure != nil)
        #expect((8..<8.5).contains(stage.time))
    }

    @Test("a read that starts after the timeout confirms nothing, but the screen still comes to rest", arguments: ["appears", "goes"])
    func afterTimeout(_ part: String) async throws {
        let stage = Stage { [button, placed] in ($0 < 0.7) == (part == "appears") ? [button] : [button, placed] }
        let options = part == "appears" ? ["--expect", "Order placed"] : ["--expect-gone", "Order placed"]
        let before = part == "appears" ? [button] : [button, placed]
        let (settle, expect) = try await stage.run(options[0], options[1], "--expect-timeout", "0.2", before: before)
        #expect(try #require(expect.failure).error.hasPrefix("The action was sent once, but in 0.2s "))
        #expect(settle.outcome == .changed && settle.aliasesUsable)
    }

    @Test("an element that comes back after the timeout is not gone")
    func comesBackLate() async throws {
        let old = entry("New order"), other = entry("Loading", at: 2, y: 200)
        let stage = Stage { $0 < 0.3 ? [other] : [old] }
        let (_, expect) = try await stage.run("--expect-gone", "New order", "--expect-timeout", "0.2", before: [old])
        #expect(expect.failure != nil)
    }

    @Test("a screen that cannot be read leaves the result unknown", arguments: [0, 2.0])
    func unknown(failFrom: TimeInterval) async throws {
        let stage = Stage { [button] _ in [button] }
        stage.failFrom = failFrom
        let (settle, expect) = try await stage.run("--expect", "Order placed", before: [button])
        let failure = try #require(ActionFailure(expect: expect, settle: settle))
        #expect(failure.sent)
        #expect(failure.message == "The action was sent once, but its result is unknown: the screen could not be read (bridge closed).")
        #expect(ActionObservation.text(settle, expect: expect) == nil)
    }

    @Test("an element that went away before the read failed can have come back")
    func goneThenUnreadable() async throws {
        let stage = Stage { _ in [entry("Loading")] }
        stage.failFrom = 0.2
        let (_, expect) = try await stage.run("--expect-gone", "New order", before: [entry("New order")])
        #expect(try #require(expect.failure).error.contains("unknown"))
    }

    // MARK: - Nothing sent

    @Test("a result that is already on the screen is refused before the action")
    func alreadyThere() throws {
        let failure = try #require(try refusal("--expect", "Order placed", before: [button, placed]))
        #expect(!failure.sent)
        #expect(failure.message.hasPrefix("Nothing was sent. --expect \"Order placed\" already matches StaticText \"Order placed\""))
        #expect(try refusal("--expect-label-contains", "placed", before: [placed])?.sent == false)
        #expect(try refusal("--expect-id", "receipt", before: [entry("Total", id: "receipt")])?.sent == false)
    }

    @Test("an element that is not there cannot go away")
    func alreadyGone() throws {
        let failure = try #require(try refusal("--expect-gone", "New order", before: [button]))
        #expect(!failure.sent)
        #expect(failure.message.hasPrefix("Nothing was sent. --expect-gone \"New order\" matches no element"))
    }

    // MARK: - Elements of a deep read

    @Test("an element of a deep read proves nothing when the deep read before the action failed")
    func deepAfterFailure() async throws {
        let deep = entry("Order placed", role: "StaticText", at: 2, y: 100, deep: true)
        let unclear = try await Stage { [button] _ in [button, deep] }
            .run("--expect", "Order placed", before: [button, deep], deepFails: true)
        #expect(try #require(unclear.expect.failure).error.contains("its result is unknown: the read before it did not get the deeper tree"))
        let clear = try await Stage { [button] _ in [button, deep] }.run("--expect", "Order placed", before: [button])
        #expect(clear.expect.failure == nil)
    }

    @Test("deep reads that fail after the action do not show that an element went away")
    func deepFailureIsNotGone() async throws {
        let deep = entry("New order", at: 2, deep: true)
        let stage = Stage { [button] _ in [button, deep] }
        stage.deepFailsFrom = 0
        let (_, expect) = try await stage.run("--expect-gone", "New order", before: [button, deep])
        #expect(expect.gone == nil)
        #expect(try #require(expect.failure).error.contains("its result is unknown: the last read did not get the deeper tree"))
    }

    @Test("a quick read during a later movement does not take back that an element of a deep read is gone")
    func deepGoneThenMovement() async throws {
        let deep = entry("New order", at: 2, deep: true), late = entry("Total", at: 3, y: 200, deep: true)
        // At rest without the element, then a movement right before the timeout.
        let stage = Stage { [button, placed] in $0 < 0.05 ? [button, deep] : $0 < 0.95 ? [button, late] : [button, placed, late] }
        let (settle, expect) = try await stage.run("--expect-gone", "New order", "--expect-timeout", "0.9", before: [button, deep])
        #expect(expect.failure == nil)
        #expect(settle.outcome == .changed)
    }

    @Test("of two elements with the name, the one of the deeper tree counts too")
    func normalAndDeep() async throws {
        let normal = entry("New order", at: 2, y: 200), deep = entry("New order", at: 3, y: 300, deep: true)
        let stage = Stage { [button] in $0 < 0.2 ? [button, normal, deep] : [button, deep] }
        stage.deepFailsFrom = 0
        let (_, expect) = try await stage.run("--expect-gone", "New order", before: [button, normal, deep])
        #expect(try #require(expect.failure).error.contains("its result is unknown"))
    }

    @Test("an element of a deep read that really goes away is confirmed")
    func deepGoes() async throws {
        let deep = entry("New order", at: 2, deep: true)
        let stage = Stage { [button] in $0 < 0.5 ? [button, deep] : [button] }
        #expect(try await stage.run("--expect-gone", "New order", before: [button, deep]).expect.failure == nil)
    }

    @Test("a late element of a deep read is not older than the end of the watch")
    func lateDeep() async throws {
        let deep = entry("Order placed", role: "StaticText", at: 2, y: 100, deep: true)
        let stage = Stage { [button] in $0 < 3 ? [button] : [button, deep] }
        let (settle, expect) = try await stage.run("--expect", "Order placed", before: [button])
        #expect(settle.seconds >= (try #require(expect.appeared?.after)))
    }

    @Test("a read without the deep elements does not show that one of them went away")
    func deepIsNotGone() async throws {
        let deep = entry("New order", at: 2, deep: true)
        let stage = Stage { [button] _ in [button, deep] }
        let (_, expect) = try await stage.run("--expect-gone", "New order", before: [button, deep])
        #expect(expect.failure != nil)
    }

    // MARK: - Options and output

    @Test("wrong options are refused", arguments: [
        (["--expect", "a", "--expect-id", "b"], "Use only one of"),
        (["--expect", " "], "--expect must not be empty"),
        (["--expect-gone", ""], "--expect-gone must not be empty"),
        (["--expect-timeout", "3"], "needs --expect"),
        (["--expect", "a", "--expect-timeout", "0"], "above 0"),
    ])
    func options(_ arguments: [String], _ fragment: String) throws {
        let options = try ExpectOptions.parse(arguments)
        let error = #expect(throws: ValidationError.self) { try options.validate(settle: SettleOptions.parse([])) }
        #expect(try #require(error).message.contains(fragment))
    }

    @Test("--no-wait cannot be combined with an expected result")
    func noWait() throws {
        let settle = try SettleOptions.parse(["--no-wait"])
        #expect(throws: ValidationError.self) { try ExpectOptions.parse(["--expect-gone", "a"]).validate(settle: settle) }
        try ExpectOptions.parse([]).validate(settle: settle)
    }

    @Test("the JSON of a failure says whether the action was sent; other errors stay as they are")
    func json() throws {
        func keys(_ error: Error) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: JSONEnvelopeWriter.encodeError(error)) as? [String: Any])
        }
        let settle = ActionObservation(outcome: .noChange, seconds: 1, reads: 2)
        let sent = try keys(ActionFailure(message: "m", hint: "h", sent: true, settle: settle))
        #expect(sent["sent"] as? Bool == true)
        #expect((sent["settle"] as? [String: Any])?["outcome"] as? String == "no_change")
        #expect(try keys(ActionFailure(message: "m", hint: nil, sent: false))["sent"] as? Bool == false)
        #expect(Set(try keys(WaitError.nothingToWaitFor).keys) == ["ok", "error"])
        #expect(String(decoding: try JSONEncoder().encode(DaemonErrorResponse(error: "e")), as: UTF8.self).contains("sent") == false)
    }
}
