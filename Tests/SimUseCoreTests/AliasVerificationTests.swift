// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore
import Testing

@Suite("Numbered target verification")
struct AliasVerificationTests {
    typealias Snapshot = OutlineCache.Payload
    typealias Entry = Snapshot.Entry

    private func entry(_ x: Int, _ label: String = "Save", id: String? = nil, order: Int = 0) -> Entry {
        Entry(aliases: .init(at: x), role: "Button", label: label, x: x, y: 10,
              w: 10, h: 10, uniqueId: id, sourceIndex: order)
    }

    private func snapshot(_ entries: [Entry], _ app: String = "app", legacy: Bool = false) -> Snapshot {
        Snapshot(version: 1, udid: "device", capturedAt: "", screen: .init(width: 200, height: 400),
                 entries: entries, snapshotId: legacy ? nil : "snapshot", appPackage: app)
    }

    @Test func followsIdentifierEvenWhenNamesRepeat() throws {
        let left = entry(20, id: "left")
        let old = snapshot([left, entry(40, id: "right")])
        let moved = entry(40, id: "left")
        let check = AliasVerification(target: left, cached: old)
        #expect(check.shouldProbe)
        #expect(check.matchesPoint(snapshot([left])))
        #expect(!check.matchesPoint(snapshot([entry(20, id: "right")])))
        #expect(!check.matchesPoint(snapshot([left], "other")))
        #expect(try check.resolve(in: snapshot([entry(20, id: "right"), moved])) == moved)
        #expect(throws: AliasVerification.Failure.self) {
            try check.resolve(in: snapshot([entry(20, id: "right")]))
        }
    }

    @Test("a numbered target needs a deep read only when an element of such a read is it or looks like it")
    func deepReadForTheCheck() {
        func deep(_ x: Int, _ label: String, id: String? = nil) -> Entry {
            Entry(aliases: .init(at: x), role: "Button", label: label, x: x, y: 10, w: 10, h: 10, uniqueId: id, deep: true)
        }
        let save = entry(20, id: "save"), week = deep(40, "Week")
        #expect(!AliasVerification.needsDeepRead(for: save, in: snapshot([save, week])))
        #expect(AliasVerification.needsDeepRead(for: week, in: snapshot([save, week])))
        #expect(AliasVerification.needsDeepRead(for: save, in: snapshot([save, deep(40, "Save")])))
        #expect(AliasVerification.needsDeepRead(for: save, in: snapshot([save, deep(40, "Other", id: "save")])))
        #expect(snapshot([save, week]).withoutDeepElements.entries == [save])
    }

    @Test("An off-centre touch from the cache takes the full read, not the point probe")
    func staleActivationPoint() throws {
        // A row with a switch: centre 201, width 330, touched at 337. It became
        // narrower around the same centre, and the switch is at 265 now.
        func row(width: Int, touch: Int) -> Entry {
            Entry(aliases: .init(at: 1), role: "CheckBox", label: "Notify", x: 201, y: 497, w: width, h: 28,
                  uniqueId: "notify", sourceIndex: 0, touch: Outline.Point(x: touch, y: 497))
        }
        let cached = row(width: 330, touch: 337)
        let live = snapshot([row(width: 180, touch: 265)])

        // The centre did not move, so a probe of the centre would pass and the
        // tap would go to 337, outside the row that ends at 291.
        let centre = AliasVerification(target: cached, cached: snapshot([cached]))
        #expect(centre.shouldProbe)

        let tap = AliasVerification(target: cached, cached: snapshot([cached]), touchesActivationPoint: true)
        #expect(!tap.shouldProbe)
        #expect(!tap.matchesPoint(live))
        #expect(try tap.resolve(in: live).touchX == 265)

        // A target that is touched at its centre keeps the point probe.
        let plain = entry(20, id: "plain")
        #expect(AliasVerification(target: plain, cached: snapshot([plain]), touchesActivationPoint: true).shouldProbe)
    }

    @Test func refusesAnActionThatReusesAnIdentifier() {
        for android in [false, true] {
            func action(_ label: String, at x: Int) -> Entry {
                Entry(aliases: .init(at: 1), role: "Button", label: label, x: x, y: 10,
                      w: 10, h: 10, uniqueId: android ? nil : "action",
                      resourceId: android ? "action" : nil, sourceIndex: 0)
            }
            let save = action("Save", at: 20)
            let check = AliasVerification(target: save, cached: snapshot([save]))
            #expect(!check.matchesPoint(snapshot([action("Delete", at: 20)])))
            for x in [20, 40] {
                #expect(throws: AliasVerification.Failure.self) {
                    try check.resolve(in: snapshot([action("Delete", at: x)]))
                }
            }
        }
    }

    @Test func repeatedActionsRequireTheSameGroupHeaders() throws {
        func grouped(_ names: [String], kind: String = "group") -> Snapshot {
            let entries = names.enumerated().map { index, name in
                Outline.Entry(
                    aliases: .init(at: index + 1), role: "Button", label: "Save",
                    frame: .init(x: 20, y: 50 + index * 100, width: 60, height: 40),
                    region: .init(kind: kind, label: name), states: []
                )
            }
            var outline = Outline(text: "", entries: entries,
                                  screen: .init(x: 0, y: 0, width: 200, height: 400), appLabel: "App")
            outline.sourceIndices = Array(entries.indices)
            return OutlineCache.makePayload(outline: outline, udid: "device", appPackage: "app")
        }
        let old = grouped(["Alice", "Bob"])
        let check = AliasVerification(target: old.entries[0], cached: old)
        #expect(try check.resolve(in: grouped(["Alice", "Bob"])) == old.entries[0])
        for changed in [grouped(["Bob", "Alice"]), grouped(["Alice", "Bob"], kind: "toolbar")] {
            #expect(throws: AliasVerification.Failure.self) { try check.resolve(in: changed) }
        }
    }

    @Test func repeatedIDsNeedDistinctNames() throws {
        let button = entry(20, id: "row")
        let old = snapshot([button, entry(40, "Close", id: "row")])
        let check = AliasVerification(target: button, cached: old)
        #expect(!check.matchesPoint(snapshot([entry(20, "Close", id: "row")])))
        #expect(try check.resolve(in: snapshot([entry(20, "Close", id: "row"), entry(40, id: "row")])).x == 40)
    }

    @Test func followsNameAndRejectsMissingOrUntrustedReads() throws {
        let button = entry(20)
        let check = AliasVerification(target: button, cached: snapshot([button]))
        #expect(check.matchesPoint(snapshot([button])))
        #expect(try check.resolve(in: snapshot([entry(40)])).x == 40)
        for live in [snapshot([]), snapshot([button], "other"), snapshot([button, entry(40)])] {
            #expect(throws: AliasVerification.Failure.self) { try check.resolve(in: live) }
        }
        let legacy = AliasVerification(target: button, cached: snapshot([button], legacy: true))
        #expect(!legacy.shouldProbe)
        #expect(throws: AliasVerification.Failure.self) { try legacy.resolve(in: snapshot([button])) }
    }

    @Test func comparesRepeatedFramesInSourceOrder() throws {
        let first = entry(20)
        let old = snapshot([first, entry(40, order: 1)])
        let check = AliasVerification(target: first, cached: old)
        #expect(!check.shouldProbe)
        #expect(try check.resolve(in: old) == first)
        do {
            _ = try check.resolve(in: snapshot([entry(20, order: 1), entry(40)]))
            Issue.record("An ambiguous swap must fail")
        } catch {
            #expect(error.localizedDescription.contains("20,10"))
            #expect(error.localizedDescription.contains("40,10"))
            #expect(error.localizedDescription.contains("sim-use ui"))
        }
    }

    @Test func rejectsChangedContextButIgnoresStatusClock() throws {
        func clock(_ time: String) -> Entry {
            Entry(aliases: .init(at: 1), role: "StaticText", label: time, x: 72, y: 28,
                  w: 36, h: 18, sourceIndex: 3)
        }
        let pair = [entry(20), entry(40, order: 1)]
        let old = snapshot(pair + [entry(60, "Before"), clock("9:59")])
        let check = AliasVerification(target: pair[0], cached: old)
        #expect(try check.resolve(in: snapshot(pair + [entry(60, "Before"), clock("10:00")])) == pair[0])
        #expect(throws: AliasVerification.Failure.self) {
            try check.resolve(in: snapshot(pair + [entry(60, "After"), clock("9:59")]))
        }
    }

    /// After an action the cache has the numbers that were printed, and a
    /// fresh read counts from 1.
    @Test func sameNameControlsUnderOtherNumbersAreTheSameScreen() throws {
        func open(at number: Int, x: Int, order: Int) -> Entry {
            Entry(aliases: .init(at: number), role: "Button", label: "Open", x: x, y: 100,
                  w: 10, h: 10, sourceIndex: order)
        }
        let cached = snapshot([open(at: 2, x: 20, order: 0), open(at: 3, x: 60, order: 1)])
        let check = AliasVerification(target: cached.entries[0], cached: cached)
        let live = snapshot([open(at: 1, x: 20, order: 0), open(at: 2, x: 60, order: 1)])
        #expect(try check.resolve(in: live) == cached.entries[0])
        // The two in the other order of traversal are not the same screen.
        let swapped = snapshot([open(at: 1, x: 20, order: 1), open(at: 2, x: 60, order: 0)])
        #expect(throws: AliasVerification.Failure.self) { try check.resolve(in: swapped) }
    }

    @Test func refusesAnIdentifierThatBecomesAmbiguous() {
        let left = entry(20, id: "left")
        let check = AliasVerification(target: left, cached: snapshot([left]))
        #expect(throws: AliasVerification.Failure.self) {
            try check.resolve(in: snapshot([left, entry(40, id: "left")]))
        }
    }
}
