// SPDX-License-Identifier: Apache-2.0
import Foundation
@testable import iOSSimBackend
import SimUseCore
import Testing

@Suite("Web taps with a vertical Safari toolbar") @MainActor
struct SideToolbarTapTests {
    private func page(_ height: Int, share: (Int, Int)? = (394, 488), open: (Int, Int)? = (394, 596),
                      address: String = "example.org", pid: Int = 23, web: Bool = false,
                      urlID: String? = "URL", frequent: Bool = true) throws -> [AccessibilityElement] {
        let identifier = urlID.map { "\"\($0)\"" } ?? "null"
        let updates = frequent ? #"["UpdatesFrequently"]"# : "[]"
        var children = [#"{"type":"GenericElement","AXUniqueId":\#(identifier),"traits":\#(updates),"AXValue":"\#(address)","pid":42,"frame":{"x":180,"y":23,"width":51,"height":\#(height)}}"#]
        for (id, point) in [("ShareButton", share), ("OpenInSafariButton", open)] {
            guard let (x, y) = point else { continue }
            let traits = web ? #"["WebContent"]"# : "[]"
            children.append(#"{"type":"Button","AXUniqueId":"\#(id)","pid":42,"traits":\#(traits),"frame":{"x":\#(x),"y":\#(y),"width":48,"height":48}}"#)
        }
        let json = #"[{"type":"Application","pid":\#(pid),"frame":{"x":0,"y":0,"width":466,"height":678},"children":[\#(children.joined(separator: ","))]}]"#
        return try JSONDecoder().decode([AccessibilityElement].self, from: Data(json.utf8))
    }

    @Test func addressWithoutIdentifier() throws {
        let tree = try page(14)
        let before = try #require(SideToolbar(in: tree))
        #expect(try before.expanded(in: page(20, urlID: nil)))
        #expect(try SideToolbar(in: page(14, urlID: nil)) != nil)
        #expect(try SideToolbar(in: page(14, urlID: "Title")) == nil)
        #expect(try SideToolbar(in: page(14, urlID: nil, frequent: false)) == nil)
    }

    @Test func eitherSide() throws {
        for x in [24, 394] {
            let before = try #require(SideToolbar(in: page(14, share: (x, 488), open: (x, 596))))
            #expect(try before.expanded(in: page(20, share: (x, 488), open: (x, 596))))
        }
    }

    @Test func upperButtonKeepsSmallAddress() throws {
        let before = try #require(SideToolbar(in: page(14)))
        #expect(try !before.expanded(in: page(14)))
        #expect(try !before.expanded(in: page(15)))
    }

    @Test func phone17ProLandscape() throws {
        #expect(try SideToolbar(in: page(20, share: (664, 3), open: (752, 3))) == nil)
        #expect(try SideToolbar(in: page(14, share: nil, open: nil)) == nil)
    }

    @Test func duoInnerPortrait() throws {
        #expect(try SideToolbar(in: page(20, share: (482, 875), open: (591, 875))) == nil)
        #expect(try SideToolbar(in: page(14, share: nil, open: nil)) == nil)
    }

    @Test func requiresSamePageAndNativeButtons() throws {
        let before = try #require(SideToolbar(in: page(14)))
        #expect(try !before.expanded(in: page(20, address: "other.org")))
        #expect(try !before.expanded(in: page(20, pid: 78)))
        #expect(try !before.expanded(in: page(20, open: nil)))
        #expect(try !before.expanded(in: page(20, web: true)))
    }

    @Test("Only an expanding bar warns when the second read reaches the deadline", arguments: [20, 15])
    func movingAddress(height: Int) async throws {
        let first = try page(14)
        let second = try page(height)
        let toolbar = try #require(SideToolbar(in: first))
        let last = IOSSimActionSettle.LastRead()
        var time = 0.0
        let result = await ActionSettle.observe(
            baseline: OutlineFormatter.render(tree: first).entries.map(OutlineDiff.Item.init),
            settings: .init(quiet: 0.3, timeout: 3), now: { time }, sleep: { time += $0 },
            fetch: { _ in
                last.tree = time == 0 ? first : second
                time += 1.5
                let outline = OutlineFormatter.render(tree: last.tree)
                return WaitSnapshot(appLabel: outline.appLabel, entries: outline.entries)
            })
        let observation = result.observation
        #expect(observation.outcome == .notSettled)
        #expect(observation.reads == 2 && observation.changed == 1)
        #expect(!observation.aliasesUsable)
        var tap = IOSSimTapCommand.ExecutionResult(x: 191, y: 449)
        tap.settle = observation
        last.inspect(for: observation.outcome) { tree, _ in
            if toolbar.expanded(in: tree) { tap.addressBarOpened = true }
        }
        if height == 20 {
            #expect(tap.actionFailure?.sent == true)
            #expect(tap.actionFailure?.settle == observation)
        } else {
            #expect(tap.actionFailure == nil)
        }
        last.inspect(for: .unknown) { _, _ in Issue.record("A failed read must not reuse the previous tree") }
    }

    @Test func uncertainTapSurvivesDaemonRoundTrip() throws {
        var result = IOSSimTapCommand.ExecutionResult(x: 191, y: 449)
        result.settle = ActionObservation(outcome: .changed, seconds: 1, reads: 3)
        result.addressBarOpened = true
        let data = try JSONEncoder().encode(result)
        let decoded = try JSONDecoder().decode(IOSSimTapCommand.ExecutionResult.self, from: data)
        #expect(!decoded.outputText.contains("successfully"))
        let failure = try #require(decoded.actionFailure)
        #expect(failure.sent && failure.settle == result.settle)
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEnvelopeWriter.encodeError(failure)) as? [String: Any])
        #expect(json["sent"] as? Bool == true)
        #expect(json["ok"] as? Bool == false)
        #expect(json["settle"] != nil)
    }

    @Test("A point miss uses the current toolbar; an ordinary hit needs no second read", arguments: [true, false])
    func rotatedAlias(moved: Bool) async throws {
        typealias Entry = OutlineCache.Payload.Entry
        let target = Entry(aliases: .init(at: 1), role: "Button", label: "Pay", x: 140, y: 120, w: 80, h: 40, uniqueId: "pay")
        let cached = OutlineCache.Payload(
            version: 1, udid: "00000000-0000-0000-0000-000000000000", capturedAt: "", screen: .init(width: 669, height: 951),
            entries: [target,
                      Entry(aliases: .init(at: 2), role: "Button", label: "Share", x: 400, y: 850, w: 48, h: 48, uniqueId: "ShareButton"),
                      Entry(aliases: .init(at: 3), role: "Button", label: "Open", x: 500, y: 850, w: 48, h: 48, uniqueId: "OpenInSafariButton")],
            snapshotId: "previous", processID: 999999)
        func button(at position: Int) -> String {
            #"""
            {"type":"Button","AXLabel":"Pay","AXUniqueId":"pay","traits":["WebContent"],"pid":999999,
             "frame":{"x":\#(position),"y":\#(position),"width":80,"height":40}}
            """#
        }
        // The two buttons have different widths but the same centre column.
        let live = #"""
            [{"type":"Application","pid":999999,"frame":{"x":0,"y":0,"width":951,"height":669},"children":[
              \#(button(at: 200)),
              {"type":"GenericElement","AXUniqueId":"URL","AXValue":"example.org","pid":42,
               "frame":{"x":180,"y":23,"width":51,"height":14}},
              {"type":"Button","AXUniqueId":"ShareButton","pid":42,
               "frame":{"x":398,"y":488,"width":40,"height":48}},
              {"type":"Button","AXUniqueId":"OpenInSafariButton","pid":42,
               "frame":{"x":394,"y":596,"width":48,"height":48}}
            ]}]
            """#
        var reads = 0
        var toolbar: SideToolbar?
        let (match, _, _) = try await IOSSimTapCommand.verifiedTarget(target, cached: cached, touch: .activation, inspectWebTarget: { toolbar = $0 }) { point in
            reads += 1
            let json = point == nil ? live : (moved ? "[]" : button(at: 100))
            return AccessibilityFetcher.FetchResult(data: Data(json.utf8), calibration: nil)
        }
        #expect(reads == (moved ? 2 : 1))
        #expect(match.x == (moved ? 240 : 140))
        if moved {
            let before = try #require(toolbar)
            #expect(try before.expanded(in: page(20, pid: 999999)))
        } else {
            #expect(toolbar == nil)
        }
    }
}
