// SPDX-License-Identifier: Apache-2.0
import Foundation
@testable import SimUseCore
import Testing

@Suite("Usage errors")
struct UsageErrorTests {
    @Test("--json counts at every place before the terminator", arguments: [
        (["tap", "--json", "--bad"], true),
        (["--json", "tap"], true),
        (["type", "--bad", "--", "--json"], false),
        (["type", "--json", "--", "text"], true),
        (["tap", "@1"], false),
        ([], false),
    ])
    func jsonRequest(arguments: [String], expected: Bool) {
        #expect(UsageError.wantsJSON(arguments) == expected)
    }

    @Test("the text for the terminal becomes the error and the hint", arguments: [
        // ArgumentParser
        ("Error: Bad value.\nHelp:  --x <x>  The X.\nUsage: sim-use tap\n  See 'sim-use tap --help'", "Bad value.",
         "Help:  --x <x>  The X.\nUsage: sim-use tap\n  See 'sim-use tap --help'"),
        // The redirects of the entry points
        ("Error: No such command.\n\nHint: Use this:\n\n    sim-use ios key 40\n", "No such command.", "Use this:\n\n    sim-use ios key 40"),
        ("Error: Only this.\n", "Only this.", nil),
    ])
    func split(text: String, message: String, hint: String?) {
        let error = UsageError(text: text)
        #expect(error.errorDescription == message)
        #expect(error.hint == hint)
    }

    @Test("a message of more than one line stays whole")
    func longMessage() {
        let error = UsageError(text: "Error: One.\nTwo.\nUsage: sim-use tap", message: "One.\nTwo.")
        #expect(error.errorDescription == "One.\nTwo.")
        #expect(error.hint == "Usage: sim-use tap")
    }

    @Test("the envelope is one line and says that the usage is wrong")
    func envelope() throws {
        let bytes = try JSONEnvelopeWriter.encodeError(UsageError(text: "Error: Bad.\nUsage: sim-use tap\n  See more"))
        #expect(String(decoding: bytes, as: UTF8.self)
            == #"{"error":"Bad.","hint":"Usage: sim-use tap\n  See more","ok":false,"usage":true}"#)
    }

    @Test("the redirect of the Linux build gives a hint")
    func linuxRedirect() throws {
        let error = UsageError(text: try #require(LinuxBuildVerbRedirects.message(for: ["viewer", "--json"])))
        #expect(error.errorDescription == "`sim-use viewer` is not available in the Linux build (Android only).")
        #expect(error.hint == "Use the macOS build for the Viewer.")
    }
}
