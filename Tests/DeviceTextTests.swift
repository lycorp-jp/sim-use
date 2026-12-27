// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
import DeviceInputProtocol
import Foundation
import SimUseCore
import Testing

@Suite("Verify the text of a physical device")
struct DeviceTextTests {
    private func field(_ value: String? = "", id: String = "field", pid: Int = 5, traits: [String] = []) throws -> AccessibilityElement {
        let node: [String: Any] = ["type": "TextField", "pid": pid, "AXUniqueId": id, "AXValue": value as Any,
            "enabled": true, "traits": ["TextEntry", "IsEditing"] + traits, "frame": ["x": 1, "y": 2, "width": 100, "height": 28]]
        return try JSONDecoder().decode(AccessibilityElement.self, from: JSONSerialization.data(withJSONObject: node))
    }

    @Test("The complete insertion is new, at any caret position")
    func insertion() throws {
        for (before, text, after) in [("", "中文🪷", "中文🪷"), ("ab", "ba", "abab"), ("123", "@", "1@23"),
                                      (" X", "  ", "   X"), ("old", "old", "oldold")] {
            let target = try DeviceTextField([field(before)])
            #expect(try target.verify([field(after)], text: text, paste: false) == .matched)
        }
    }

    @Test("An old match, a partial insert and a changed target cannot pass")
    func mismatch() throws {
        let target = try DeviceTextField([field("old")])
        for node in try [field("old"), field("oldol"), field("oldold", id: "other"), field("oldold", pid: 9), field("oldold!")] {
            #expect(throws: DeviceTextFailure.self) { try target.verify([node], text: "old", paste: false) }
        }
        do {
            _ = try DeviceTextField([field()]).verify([field("Hello\u{2006}123")], text: "Hello123", paste: false)
            Issue.record("The input method changed the text")
        } catch let failure as DeviceTextFailure {
            #expect(!failure.localizedDescription.contains("Hello"))
            #expect(["8", "9", "6"].allSatisfy { failure.localizedDescription.contains($0) })
        }
    }

    @Test("Report zero or multiple editing fields without guessing")
    func focus() throws {
        for fields in try [[], [field(), field(id: "second")]] {
            do { _ = try DeviceTextField(fields); Issue.record("A field was guessed") }
            catch { #expect(error.localizedDescription.contains("\(fields.count)")) }
        }
    }

    @Test("A secure field and missing web values are not verified")
    func privateValues() throws {
        for (trait, result) in [("SecureTextField", TextVerification.secure), ("WebContent", .unreadableWeb)] {
            let element = try field(nil, traits: [trait])
            #expect(try DeviceTextField([element]).verify([element], text: "sample", paste: false) == result)
        }
    }

    @Test("A paste prompt needs a separate action, not a second paste")
    func permission() throws {
        let button = try JSONDecoder().decode(AccessibilityElement.self, from: Data(#"{"type":"Button","AXLabel":"Allow Paste"}"#.utf8))
        let target = try DeviceTextField([field()])
        let title = try JSONDecoder().decode(AccessibilityElement.self, from: Data(#"{"type":"StaticText","AXLabel":"Paste from dtpasteboardd?"}"#.utf8))
        do { _ = try target.verify([title, button], text: "x", paste: true); Issue.record("Paste has not been accepted") }
        catch let failure as DeviceTextFailure {
            #expect(failure.code == "paste_permission")
            #expect(failure.hint?.contains("tap") == true)
        }
    }
}

extension DeviceTextTests {
    @Test("Stop at a failed sequence and measure the partial insertion even with --no-wait")
    func interrupted() async throws {
        let text = String(repeating: "x", count: 150)
        var sends = 0
        let before = try field(), after = try field(String(text.prefix(65)))
        var reads = 0
        let input = DeviceText(read: { reads += 1; return reads == 1 ? [before] : [after] }, stage: { _ in Issue.record("Unexpected paste") }, send: { _ in
            sends += 1
            if sends == 2 { throw CLIError(errorDescription: "lost connection") }
            return nil
        })
        do {
            _ = try await input.perform(text, paste: false, noWait: true)
            Issue.record("A partial input is not a success")
        } catch let failure as DeviceTextFailure {
            #expect(failure.localizedDescription.contains("65"))
            #expect(!failure.localizedDescription.contains("xxx"))
        }
        #expect(sends == 2)
        #expect(reads == 2)
    }
}

extension DeviceTextTests {
    @Test("No clipboard access or keys without a focused field")
    func noField() async {
        let input = DeviceText(read: { [] }, stage: { _ in Issue.record("Wrote the clipboard") }, send: { _ in
            Issue.record("Sent a key"); return nil
        })
        await #expect(throws: DeviceTextFailure.self) { try await input.perform("Hello", paste: true, noWait: true) }
    }

    @Test("A failed pasteboard check stops Command-V")
    func failedStage() async throws {
        let target = try field()
        let input = DeviceText(read: { [target] }, stage: { _ in throw CLIError(errorDescription: "copy failed") }, send: { _ in
            Issue.record("Sent a key"); return nil
        })
        await #expect(throws: CLIError.self) { try await input.perform("Hello", paste: true, noWait: false) }
    }

    @Test("The caller can skip only the second read")
    func noWait() async throws {
        var reads = 0, sends = 0
        let input = DeviceText(read: { reads += 1; return [try field()] }, stage: { _ in }, send: { _ in sends += 1; return nil })
        let result = try await input.perform("Hello", paste: false, noWait: true)
        #expect(result.verification == .skipped)
        #expect(reads == 1 && sends == 1)
    }

    @Test("A slow read has a deadline")
    func timeout() async throws {
        let input = DeviceText(read: { try await Task.sleep(for: .seconds(30)); return [] }, stage: { _ in }, send: { _ in nil })
        #expect(try await input.readBack(limit: .milliseconds(20)) == nil)
    }
}

extension DeviceTextTests {
    @Test("An Allow Paste button of the app is not a permission prompt")
    func decoy() throws {
        let button = try JSONDecoder().decode(AccessibilityElement.self, from: Data(#"{"type":"Button","AXLabel":"Allow Paste"}"#.utf8))
        let target = try DeviceTextField([field(), button])
        #expect(try target.verify([field("sample"), button], text: "sample", paste: true) == .matched)
    }
}
