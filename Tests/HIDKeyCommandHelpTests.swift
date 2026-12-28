// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
@testable import iOSSimBackend
import XCTest

/// Guards the cross-platform error message for `key` / `key-sequence` /
/// `key-combo` when run against an Android UDID. We assert *structure*
/// (verb name, UDID, redirect targets) rather than the exact wording so
/// minor copy edits don't break the test, but a missing redirect would.
final class HIDKeyCommandHelpTests: XCTestCase {

    func testMessageEmbedsVerbName() {
        for verb in ["key", "key-sequence", "key-combo"] {
            let message = HIDKeyCommandHelp.androidUnsupportedMessage(verb: verb, udid: "emulator-5554")
            XCTAssertTrue(message.contains("`\(verb)`"), "message must quote the verb '\(verb)' in backticks; got: \(message)")
        }
    }

    func testMessageEmbedsUDID() {
        let message = HIDKeyCommandHelp.androidUnsupportedMessage(verb: "key", udid: "emulator-5554")
        XCTAssertTrue(message.contains("emulator-5554"), "UDID must appear in the error so the user can copy-paste the suggested command")
    }

    func testMessageRedirectsToTheRoutedCommand() {
        for verb in ["key", "key-sequence", "key-combo"] {
            let message = HIDKeyCommandHelp.androidUnsupportedMessage(verb: "ios \(verb)", udid: "emulator-5554")
            XCTAssertTrue(message.contains("`sim-use \(verb)`"))
            XCTAssertFalse(message.contains("sim-use ios"))
        }
    }

    func testSimulatorOnlyCommandsHaveNoKeyboardRedirect() {
        for verb in ["ios fold", "ios rotate"] {
            let message = HIDKeyCommandHelp.androidUnsupportedMessage(verb: verb, udid: "emulator-5554")
            XCTAssertFalse(message.contains("HID"))
        }
    }
}
