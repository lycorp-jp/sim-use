// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import SimUseCore

/// A clock that only moves when the engine sleeps or reads the screen,
/// so every test is exact and takes no real time.
private final class FakeScreen: @unchecked Sendable {
    var time: TimeInterval = 0
    var readCost: TimeInterval
    /// What the screen shows at a given time.
    var screen: (TimeInterval) -> [Outline.Entry]
    var reads = 0
    /// When each read started.
    var readStarts: [TimeInterval] = []

    init(readCost: TimeInterval = 0.1, screen: @escaping (TimeInterval) -> [Outline.Entry]) {
        self.readCost = readCost
        self.screen = screen
    }

    func run(_ request: WaitRequest) async throws -> WaitResult {
        try await WaitEngine.run(
            request,
            now: { self.time },
            sleep: { self.time += $0 },
            fetch: {
                self.readStarts.append(self.time)
                let entries = self.screen(self.time)
                self.time += self.readCost
                self.reads += 1
                return WaitSnapshot(appLabel: "Fixture", entries: entries)
            }
        )
    }
}

private func entry(
    _ label: String,
    role: String = "Button",
    at: Int = 1,
    x: Int = 0,
    id: String? = nil,
    resourceId: String? = nil,
    value: String? = nil
) -> Outline.Entry {
    Outline.Entry(
        aliases: Outline.Aliases(at: at),
        role: role,
        label: label,
        frame: Outline.Frame(x: x, y: 0, width: 40, height: 20),
        region: Outline.Region(kind: "content"),
        states: [],
        uniqueId: id,
        value: value,
        resourceId: resourceId
    )
}

@Suite("Reads without all elements, or with a digest only")
struct WaitIncompleteReadTests {
    private func wait(_ request: WaitRequest, _ read: @escaping (Int) -> WaitSnapshot) async throws -> WaitResult {
        var time = 0.0, reads = 0
        return try await WaitEngine.run(request, now: { time }, sleep: { time += $0 }, fetch: {
            reads += 1
            time += 0.1
            return read(reads)
        })
    }

    @Test("an incomplete read shows that an element is there, but not that it is gone")
    func absent() async throws {
        let incomplete = WaitSnapshot(appLabel: "Fixture", entries: [entry("Buy")], isIncomplete: true)
        let gone = WaitRequest(selector: WaitSelector(label: "Sell"), absent: true, stable: false, quiet: 0.3, timeout: 1, pollInterval: 0.2)
        await #expect(throws: WaitError.absenceUnproven(selector: "--label 'Sell'", timeout: 1, reads: 4)) { try await wait(gone) { _ in incomplete } }
        #expect(try await wait(gone) { $0 < 3 ? incomplete : WaitSnapshot(appLabel: "Fixture", entries: []) }.reads == 3)
        let there = WaitRequest(selector: WaitSelector(label: "Buy"), absent: false, stable: false, quiet: 0.3, timeout: 1, pollInterval: 0.2)
        #expect(try await wait(there) { _ in incomplete }.reads == 1)
    }

    @Test("equal digests are a stable screen, and a change starts the quiet time again")
    func digest() async throws {
        let stable = WaitRequest(selector: nil, absent: false, stable: true, quiet: 0.25, timeout: 3, pollInterval: 0.2)
        let result = try await wait(stable) { WaitSnapshot(appLabel: "Fixture", digest: min($0, 3), elementCount: 5, isFinal: true) }
        #expect(result.changes == 2)
        #expect(result.reads == 4)
        await #expect(throws: WaitError.notStable(timeout: 1, quiet: 0.25, reads: 4, changes: 3, appLabel: "Fixture", entryCount: 5)) {
            var stable = stable
            stable.timeout = 1
            return try await wait(stable) { WaitSnapshot(appLabel: "Fixture", digest: $0, elementCount: 5, isFinal: true) }
        }
    }
}

private func request(
    _ selector: WaitSelector? = nil,
    absent: Bool = false,
    stable: Bool = false,
    quiet: TimeInterval = 0.5,
    timeout: TimeInterval = 5,
    poll: TimeInterval = 0.25
) -> WaitRequest {
    WaitRequest(selector: selector, absent: absent, stable: stable, quiet: quiet, timeout: timeout, pollInterval: poll)
}

@Suite("WaitSelector")
struct WaitSelectorTests {
    let entries = [
        entry("Save", at: 1, id: "save"),
        entry("Save", role: "StaticText", at: 2),
        entry("Cancel order", at: 3, resourceId: "cancel"),
        entry("Name", role: "TextField", at: 4, value: "Ada"),
    ]

    @Test("a label matches every entry that shows it")
    func label() throws {
        #expect(try WaitSelector(label: "Save").matches(in: entries).count == 2)
    }

    @Test("element type narrows a label, ignoring case")
    func elementType() throws {
        let matches = try WaitSelector(label: "Save", elementType: "button").matches(in: entries)
        #expect(matches.map(\.aliases.at) == [1])
    }

    @Test("an id matches the identifier first and the resource id second")
    func identifier() throws {
        #expect(try WaitSelector(id: "save").matches(in: entries).map(\.aliases.at) == [1])
        #expect(try WaitSelector(id: "cancel").matches(in: entries).map(\.aliases.at) == [3])
        #expect(try WaitSelector(id: "missing").matches(in: entries).isEmpty)
    }

    @Test("contains, regex and value")
    func otherFields() throws {
        #expect(try WaitSelector(labelContains: "order").matches(in: entries).map(\.aliases.at) == [3])
        #expect(try WaitSelector(labelRegex: "^Sav.$").matches(in: entries).count == 2)
        #expect(try WaitSelector(value: "Ada").matches(in: entries).map(\.aliases.at) == [4])
    }

    @Test("an invalid regex is an error, not an empty match")
    func invalidRegex() {
        #expect(throws: WaitError.self) {
            _ = try WaitSelector(labelRegex: "(").matches(in: entries)
        }
    }

    @Test("element type alone is not a selector")
    func emptiness() {
        #expect(WaitSelector(elementType: "Button").isEmpty)
        #expect(!WaitSelector(id: "x").isEmpty)
    }
}

@Suite("WaitEngine")
struct WaitEngineTests {
    @Test("an element that is already there returns after one read")
    func alreadyPresent() async throws {
        let screen = FakeScreen { _ in [entry("Save")] }
        let result = try await screen.run(request(WaitSelector(label: "Save")))
        #expect(result.condition == "present")
        #expect(result.reads == 1)
        #expect(result.element?.label == "Save")
        #expect(result.matchCount == 1)
    }

    @Test("an element that appears later is found when it appears")
    func appearsLater() async throws {
        let screen = FakeScreen { $0 >= 1.0 ? [entry("Done")] : [entry("Loading")] }
        let result = try await screen.run(request(WaitSelector(label: "Done")))
        #expect(result.element?.label == "Done")
        #expect(result.elapsed >= 1.0 && result.elapsed < 1.5)
        #expect(result.reads > 1)
    }

    @Test("a missing element times out with what was last seen")
    func timesOut() async throws {
        let screen = FakeScreen { _ in [entry("Loading"), entry("Other", at: 2)] }
        await #expect(throws: WaitError.timedOut(
            selector: "--label 'Done'", absent: false, timeout: 1, reads: 3,
            appLabel: "Fixture", entryCount: 2, matchCount: 0
        )) {
            _ = try await screen.run(request(WaitSelector(label: "Done"), timeout: 1))
        }
    }

    @Test("absent waits until nothing matches")
    func absent() async throws {
        let screen = FakeScreen { $0 < 0.6 ? [entry("Loading")] : [entry("Done")] }
        let result = try await screen.run(request(WaitSelector(label: "Loading"), absent: true))
        #expect(result.condition == "absent")
        #expect(result.element == nil)
        #expect(result.elapsed >= 0.6)
    }

    @Test("absent times out while the element stays")
    func absentTimesOut() async throws {
        let screen = FakeScreen { _ in [entry("Loading")] }
        await #expect(throws: WaitError.self) {
            _ = try await screen.run(request(WaitSelector(label: "Loading"), absent: true, timeout: 1))
        }
    }

    @Test("a screen that never changes is stable after the quiet time, never after one read")
    func stableNeedsTwoReads() async throws {
        let screen = FakeScreen { _ in [entry("Save")] }
        let result = try await screen.run(request(stable: true, quiet: 0.5))
        #expect(result.condition == "stable")
        #expect(result.reads >= 2)
        #expect(result.changes == 0)
        #expect(result.elapsed >= 0.5)
    }

    @Test("stable waits for a moving element to come to rest")
    func stableAfterMovement() async throws {
        // The button slides for 0.8 s, then stays.
        let screen = FakeScreen { [entry("Save", x: Int(min($0, 0.8) * 100))] }
        let result = try await screen.run(request(stable: true, quiet: 0.5))
        #expect(result.elapsed >= 1.3)
        #expect((result.changes ?? 0) >= 1)
    }

    @Test("a screen that always changes is reported as not stable")
    func neverStable() async throws {
        let screen = FakeScreen { [entry("Tick \(Int($0 * 10))")] }
        do {
            _ = try await screen.run(request(stable: true, quiet: 0.5, timeout: 2))
            Issue.record("expected notStable")
        } catch let error as WaitError {
            guard case .notStable(_, _, _, let changes, _, _) = error else {
                Issue.record("unexpected error \(error)")
                return
            }
            #expect(changes > 0)
            #expect(error.hint?.contains("Nothing was sent") == true)
        }
    }

    @Test("selector and stable: the element is reported where it came to rest")
    func presentThenStable() async throws {
        let screen = FakeScreen { time in
            time < 0.5 ? [entry("Loading")] : [entry("Done", x: Int(min(time, 1.0) * 100))]
        }
        let result = try await screen.run(request(WaitSelector(label: "Done"), stable: true, quiet: 0.5))
        #expect(result.condition == "present+stable")
        #expect(result.element?.frame.x == 100)
    }

    @Test("present+stable fails when the element was there once and then went away")
    func transientMatchIsNotPresent() async throws {
        let screen = FakeScreen { $0 < 0.2 ? [entry("Done")] : [entry("Other")] }
        do {
            let result = try await screen.run(request(WaitSelector(label: "Done"), stable: true, quiet: 0.5, timeout: 2))
            Issue.record("expected a timeout, got \(result.line)")
        } catch let error as WaitError {
            guard case .timedOut(_, false, _, _, _, _, 0) = error else {
                Issue.record("unexpected error \(error)")
                return
            }
        }
    }

    @Test("absent+stable fails when the element comes back and stays")
    func transientAbsenceIsNotAbsent() async throws {
        let screen = FakeScreen { $0 < 0.2 ? [entry("Other")] : [entry("Loading")] }
        do {
            let result = try await screen.run(
                request(WaitSelector(label: "Loading"), absent: true, stable: true, quiet: 0.5, timeout: 2)
            )
            Issue.record("expected a timeout, got \(result.line)")
        } catch let error as WaitError {
            guard case .timedOut(_, true, _, _, _, _, 1) = error else {
                Issue.record("unexpected error \(error)")
                return
            }
        }
    }

    @Test("a match that flickers and then stays is reported from the last read")
    func flickerThenSustained() async throws {
        let screen = FakeScreen { time in
            if time < 0.2 { return [entry("Done", x: 5)] }
            if time < 0.9 { return [entry("Other")] }
            return [entry("Done", x: 77)]
        }
        let result = try await screen.run(request(WaitSelector(label: "Done"), stable: true, quiet: 0.5))
        #expect(result.element?.frame.x == 77)
        #expect(result.elapsed >= 1.4)
    }

    @Test("no read starts at or after the deadline")
    func noReadAfterDeadline() async throws {
        let late = FakeScreen(readCost: 0.1) { _ in [entry("Other")] }
        await #expect(throws: WaitError.self) {
            _ = try await late.run(request(WaitSelector(label: "Done"), timeout: 0.2, poll: 1))
        }
        #expect(late.readStarts.allSatisfy { $0 < 0.2 })
        #expect(late.reads == 1)

        // Reads of 0.4 s, quiet 0.5 s, timeout 0.55 s: a second read would
        // have to start after the deadline.
        let slow = FakeScreen(readCost: 0.4) { _ in [entry("Save")] }
        do {
            _ = try await slow.run(request(stable: true, quiet: 0.5, timeout: 0.55))
            Issue.record("expected notStable")
        } catch let error as WaitError {
            #expect(error == .notStable(timeout: 0.55, quiet: 0.5, reads: 1, changes: 0, appLabel: "Fixture", entryCount: 1))
            #expect(error.errorDescription?.contains("before two reads") == true)
            #expect(error.hint?.contains("Raise --timeout") == true)
        }
        #expect(slow.readStarts.allSatisfy { $0 < 0.55 })
    }

    @Test("a duration that is not finite is refused")
    func nonFiniteDurations() async {
        let screen = FakeScreen { _ in [entry("Save")] }
        await #expect(throws: WaitError.invalidDuration(flag: "--timeout")) {
            _ = try await screen.run(request(stable: true, timeout: .infinity))
        }
        await #expect(throws: WaitError.invalidDuration(flag: "--quiet")) {
            _ = try await screen.run(request(stable: true, quiet: .nan))
        }
        await #expect(throws: WaitError.invalidDuration(flag: "--poll-interval")) {
            _ = try await screen.run(request(stable: true, poll: .infinity))
        }
        #expect(screen.reads == 0)
    }

    @Test("a renumbered list with the same content is the same screen")
    func aliasesDoNotCount() async throws {
        var flip = false
        let screen = FakeScreen { _ in
            flip.toggle()
            return [entry("Save", at: flip ? 1 : 7)]
        }
        let result = try await screen.run(request(stable: true, quiet: 0.3))
        #expect(result.changes == 0)
    }

    @Test("requests with nothing to wait for or a bad duration are refused before any read")
    func invalidRequests() async {
        let screen = FakeScreen { _ in [] }
        await #expect(throws: WaitError.nothingToWaitFor) { _ = try await screen.run(request()) }
        await #expect(throws: WaitError.nothingToWaitFor) {
            _ = try await screen.run(request(WaitSelector(elementType: "Button")))
        }
        await #expect(throws: WaitError.invalidDuration(flag: "--timeout")) {
            _ = try await screen.run(request(stable: true, timeout: 0))
        }
        #expect(screen.reads == 0)
    }

    @Test("the result line names what happened")
    func resultLine() {
        let found = WaitResult(
            condition: "present", elapsed: 0.824, reads: 3,
            element: .init(role: "Button", label: "Save", frame: .init(x: 1, y: 2, width: 3, height: 4)),
            matchCount: 2, changes: nil
        )
        #expect(found.line == "found Button \"Save\" (1,2 3x4), first of 2 matches after 0.82s (3 reads)")
        let stable = WaitResult(condition: "stable", elapsed: 0.6, reads: 2, element: nil, matchCount: nil, changes: 0)
        #expect(stable.line == "stable after 0.60s (2 reads)")
        let gone = WaitResult(condition: "absent", elapsed: 1, reads: 1, element: nil, matchCount: nil, changes: nil)
        #expect(gone.line == "gone after 1.00s (1 read)")
    }
}
