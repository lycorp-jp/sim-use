// SPDX-License-Identifier: Apache-2.0
import Foundation
@testable import iOSSimBackend
@testable import SimUseCore
import Testing

@Suite("The deeper tree in the reads for an expected result")
struct ExpectationSnapshotTests {
    /// Every read that did not get the deeper tree, also one of `auto` that saw no sign of it.
    @Test("only a deep read that succeeded knows the elements of the deeper tree", arguments: [
        (DeepReadReport.Outcome.read, false), (.notRead, true), (.failed, true), (.screenChanged, true),
    ])
    func missesDeepElements(outcome: DeepReadReport.Outcome, misses: Bool) throws {
        let watch = try #require(IOSSimActionSettle.begin(udid: "no-such-device", options: try SettleOptions.parse([])))
        let snapshot = watch.snapshot(
            report: DeepReadReport(mode: .auto, signals: [], outcome: outcome), outline: OutlineFormatter.render(tree: []))
        #expect(snapshot.missesDeepElements == misses)
        // An `auto` read without a sign still counts as at rest.
        #expect(snapshot.isPartial == (outcome == .screenChanged))
    }
}
