// SPDX-License-Identifier: Apache-2.0
import XCTest
import SimUseCore
@testable import AndroidBackend

/// Focused tests for `AndroidScreenshotCommand.friendlier(_:)`.
/// The full screenshot path needs a live emulator / bridge to test
/// end-to-end; this file pins only the error-translation helper so
/// regressions on the message text are caught in unit time.
final class AndroidMediaCommandsTests: XCTestCase {

    /// The bridge's terse `screenshot_failed` should be re-wrapped
    /// with an actionable message that names the three real causes
    /// (framework rate limit, API <30, generic failure) and points
    /// at `record-video` for fast-capture loops.
    func testFriendlierUpgradesScreenshotFailed() {
        let raw = BridgeError.applicationError(
            status: "error",
            code: "screenshot_failed",
            message: "bridge bare error"
        )
        let upgraded = AndroidScreenshotCommand.friendlier(raw)
        let desc = upgraded.localizedDescription
        XCTAssertTrue(desc.contains("rate limit"), "got: \(desc)")
        XCTAssertTrue(desc.contains("record-video"))
    }

    /// Other bridge errors must pass through unchanged — friendlier
    /// is a targeted translator, not a catch-all.
    func testFriendlierPassesThroughUnrelatedErrors() {
        let raw = BridgeError.applicationError(
            status: "error",
            code: "no_active_window",
            message: "screen mid-transition"
        )
        let result = AndroidScreenshotCommand.friendlier(raw)
        // Same case shape, same code — message untouched.
        guard case BridgeError.applicationError(_, let code, let msg) = result else {
            XCTFail("expected applicationError; got \(result)")
            return
        }
        XCTAssertEqual(code, "no_active_window")
        XCTAssertEqual(msg, "screen mid-transition")
    }
}

final class AndroidPasteCommandTests: XCTestCase {
    func testRejectsBeforeDispatch() throws {
        var command = try AndroidPasteCommand.parse([
            "private-input", "--replace", "--device", "emulator-5554", "--json",
        ])
        XCTAssertThrowsError(try command.resolveDeferredArguments()) { error in
            self.checkUnsupported(error)
        }
        XCTAssertThrowsError(try AndroidPasteCommand.performPaste(
            udid: "emulator-5554", text: "private-input", replace: false
        )) { error in
            self.checkUnsupported(error)
        }
    }

    func testDirectExecutionRejectsWithoutABridge() async throws {
        let command = try AndroidPasteCommand.parse(["private-input", "--device", "emulator-5554"])
        do {
            _ = try await command.execute()
            XCTFail("Expected a capability error")
        } catch {
            checkUnsupported(error)
        }
    }

    private func checkUnsupported(_ error: Error) {
        XCTAssertTrue(error is TargetCapabilityError)
        XCTAssertTrue(error.localizedDescription.contains("not supported on Android"))
        XCTAssertTrue(error.localizedDescription.contains("clipboard untouched"))
        XCTAssertTrue(error.localizedDescription.contains("(paste_unsupported)"))
        XCTAssertFalse(error.localizedDescription.contains("private-input"))
        XCTAssertTrue((error as? TargetCapabilityError)?.hint?.contains("sim-use type") == true)
    }

    func testLegacyBridgeErrorsDoNotClaimTheClipboardIsUntouched() {
        for code in ["clipboard_write_failed", "paste_unsupported"] {
            let raw = BridgeError.applicationError(status: "error", code: code, message: nil)
            let desc = AndroidPasteCommand.friendlier(raw).localizedDescription
            XCTAssertTrue(desc.contains("may remain on the clipboard"))
            XCTAssertTrue(desc.contains("sim-use type"))
        }
    }

    /// Untranslated codes must pass through with their original
    /// case shape so callers can pattern-match — friendlier is a
    /// targeted translator, not a catch-all.
    func testFriendlierPassesThroughUnrelatedErrors() {
        let raw = BridgeError.applicationError(
            status: "error",
            code: "tap_failed",
            message: "no element under cursor"
        )
        let result = AndroidPasteCommand.friendlier(raw)
        guard case BridgeError.applicationError(_, let code, let msg) = result else {
            XCTFail("expected applicationError; got \(result)")
            return
        }
        XCTAssertEqual(code, "tap_failed")
        XCTAssertEqual(msg, "no element under cursor")
    }
}