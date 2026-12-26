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
}
