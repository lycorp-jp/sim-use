// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
@testable import SimUseCore
import Foundation
import Testing

@Suite("Numbered target, from the read to the check")
@MainActor
struct NumberedTargetReadTests {
    private typealias FetchResult = AccessibilityFetcher.FetchResult

    /// A screen with a button "Save" at each `x`.
    private func screen(saveAt xs: [Int], outcome: DeepReadReport.Outcome? = nil) -> FetchResult {
        let buttons = xs.map {
            #"{"type":"Button","AXLabel":"Save","pid":999999,"frame":{"x":\#($0),"y":100,"width":40,"height":40}}"#
        }.joined(separator: ",")
        let tree = #"[{"type":"Application","AXLabel":"App","pid":999999,"frame":{"x":0,"y":0,"width":400,"height":800},"children":[\#(buttons)]}]"#
        return FetchResult(
            data: Data(tree.utf8), calibration: nil,
            deepRead: outcome.map { DeepReadReport(mode: .on, signals: [], outcome: $0) })
    }

    /// The point where the last `ui` saw "Save" (20) is empty now.
    private func target(in live: FetchResult) async throws -> Int {
        let udid = "00000000-0000-0000-0000-000000000000"
        let (outline, app, pid) = IOSSimDescribeUICommand.render(screen(saveAt: [20]), udid: udid)
        let cached = OutlineCache.makePayload(outline: outline, udid: udid, appPackage: app, processID: pid)
        let entry = try #require(cached.entries.first { $0.label == "Save" })
        return try await IOSSimTapCommand.verifiedTarget(entry, cached: cached, touch: .center) { point in
            point == nil ? live : FetchResult(data: Data("[]".utf8), calibration: nil)
        }.0.x
    }

    @Test("a target that moved is followed when the complete read has one element with its name")
    func followed() async throws {
        #expect(try await target(in: screen(saveAt: [80], outcome: .read)) == 100)
        #expect(try await target(in: screen(saveAt: [80], outcome: .notRead)) == 100)
    }

    @Test("a target that moved is refused when the complete read has two")
    func ambiguous() async {
        await #expect(throws: AliasVerification.Failure.self) { try await target(in: screen(saveAt: [80, 180], outcome: .read)) }
    }

    @Test("a target that moved is refused when the screen changed during the complete read")
    func screenChanged() async throws {
        let error = await #expect(throws: AliasVerification.Failure.self) {
            try await target(in: screen(saveAt: [80], outcome: .screenChanged))
        }
        #expect(error?.errorDescription?.contains("the screen changed during the live read") == true)
        #expect(error?.hint?.contains("sim-use ui") == true)
    }
}
