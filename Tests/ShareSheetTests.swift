// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

// The controls of the share sheet belong to another process, and they report
// their frames in the space of the sheet. A tap by alias must still arrive.
@Suite("Share Sheet Tests", .serialized, .enabled(if: isE2EEnabled))
struct ShareSheetTests {
    @Test("A tap on Copy in the share sheet copies the text")
    func copy() async throws {
        let udid = try TestHelpers.requireSimulatorUDID()
        try await TestHelpers.launchPlaygroundApp(to: "share-sheet-test", simulatorUDID: udid)
        try await TestHelpers.runSimUseCommand("tap --id share-button", simulatorUDID: udid)
        try await Task.sleep(nanoseconds: 4_000_000_000)

        // The labels follow the language of the simulator. The identifier does
        // not, and Copy is the first control that has it.
        let result = try await TestHelpers.runSimUseCommand("describe-ui --json --no-raw", simulatorUDID: udid)
        let envelope = try #require(try JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
        let data = try #require(envelope["data"] as? [String: Any])
        let entries = try #require(data["entries"] as? [[String: Any]])
        let copy = try #require(entries.first { $0["uniqueId"] as? String == "actionGroupCell" }, "the share sheet has no actions")
        let alias = try #require((copy["aliases"] as? [String: Any])?["at"] as? Int)
        try await TestHelpers.runSimUseCommand("tap '@\(alias)'", simulatorUDID: udid)
        try await Task.sleep(nanoseconds: 2_000_000_000)

        let ui = try await TestHelpers.getUIState(simulatorUDID: udid)
        let activity = UIStateParser.findElement(in: ui, withIdentifier: "share-activity")?.value
        #expect(activity == "com.apple.UIKit.activity.CopyToPasteboard")
    }
}
