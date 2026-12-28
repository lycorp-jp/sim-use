// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Testing
@testable import SimUse
import SimUseCore

@Suite("Keyboard routing")
struct KeyboardRoutingTests {
    @Test("All keyboard entry points accept USB HID arguments", arguments: [
        ["key", "4", "--duration", "0.2"],
        ["key-combo", "--modifiers", "224,225", "--key", "4"],
        ["key-sequence", "--keycodes", "4,5,42", "--delay", "0"],
    ])
    func parse(arguments: [String]) throws {
        for prefix in [[], ["ios"], ["android"]] {
            let command = try SimUse.parseAsRoot(prefix + arguments + ["--json", "--device", "emulator-5554"])
            let executable = try #require(command as? any SimUseExecutableCommand)
            #expect(executable.jsonOutput)
            if prefix != ["ios"] {
                #expect(!executable.daemonAllowsTransientRetry)
            }
        }
    }
}
