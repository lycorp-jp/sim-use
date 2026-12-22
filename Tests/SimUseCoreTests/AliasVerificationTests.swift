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

    @Test func refusesAnIdentifierThatBecomesAmbiguous() {
        let left = entry(20, id: "left")
        let check = AliasVerification(target: left, cached: snapshot([left]))
        #expect(throws: AliasVerification.Failure.self) {
            try check.resolve(in: snapshot([left, entry(40, id: "left")]))
        }
    }
}
