// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore
import Testing
@testable import AndroidBackend

@Suite("Android keyboard injection")
struct AndroidKeyboardTests {
    private final class Shell {
        var calls: [[String]] = []
        var sdk = "33"
        var failureAt: Int?
        var cancelAt: Int?
        var stdout = ""
        var stderr = ""

        func run(_ args: [String]) throws -> Adb.RunResult {
            calls.append(args)
            if calls.count == cancelAt { withUnsafeCurrentTask { $0?.cancel() } }
            if calls.count == failureAt { throw CLIError(errorDescription: "lost connection") }
            if args == ["getprop", "ro.build.version.sdk"] {
                return .init(stdout: sdk + "\n", stderr: "", exitCode: 0)
            }
            return .init(stdout: stdout, stderr: stderr, exitCode: 0)
        }

        func failure(_ action: HIDKeyAction) async -> Error? {
            do {
                try await AndroidKeyboard.send(action, shell: run)
                Issue.record("Expected a refusal")
                return nil
            } catch { return error }
        }
    }

    @Test("Keyboard usages have no numeric fallback")
    func mapping() async throws {
        let shell = Shell()
        try await AndroidKeyboard.send(.sequence([4, 29, 30, 39, 40, 42, 58, 69, 74, 76, 79, 82, 89], delay: 0), shell: shell.run)
        #expect(shell.calls == [["input", "keyevent", "29", "54", "8", "7", "66", "67", "131", "142", "122", "112", "22", "19", "145"]])
        let invalid = Shell()
        let error = await invalid.failure(.sequence([4, 50, 5], delay: 0.1))
        #expect(error?.localizedDescription.contains("HID 50") == true)
        #expect(error?.localizedDescription.contains("2") == true)
        #expect(invalid.calls.isEmpty)
    }

    @Test("Reject old or unknown SDK before sending modifiers", arguments: ["30", "31", "32", "", "unknown"])
    func oldSDK(sdk: String) async {
        let shell = Shell()
        shell.sdk = sdk
        let error = await shell.failure(.combo(modifiers: [224], key: 4))
        #expect(error?.localizedDescription.contains("Android 13") == true)
        #expect(shell.calls == [["getprop", "ro.build.version.sdk"]])
    }

    @Test("Control, Shift, Alt and Meta preserve sides and precede the target")
    func combo() async throws {
        let shell = Shell()
        try await AndroidKeyboard.send(.combo(modifiers: Array(224...231), key: 4), shell: shell.run)
        #expect(shell.calls.last == ["input", "keycombination", "113", "59", "57", "117", "114", "60", "58", "118", "29"])
        let invalid = Shell()
        _ = await invalid.failure(.combo(modifiers: [4], key: 5))
        _ = await invalid.failure(.combo(modifiers: [225, 225], key: 5))
        #expect(invalid.calls.isEmpty)
    }

    @Test("A timed hold requires Android 15 and uses milliseconds")
    func hold() async throws {
        let shell = Shell()
        shell.sdk = "34"
        let action = HIDKeyAction.key(42, duration: 0.25)
        _ = await shell.failure(action)
        #expect(shell.calls.count == 1)
        shell.sdk = "35"
        try await AndroidKeyboard.send(action, shell: shell.run)
        #expect(shell.calls.last == ["input", "keyevent", "--duration", "250", "67"])
    }

    @Test("input can report an error and exit zero", arguments: [true, false])
    func errorText(stderr: Bool) async {
        let shell = Shell()
        let message = "Usage: input ...\nError: Error: Unknown command: keycombination"
        if stderr { shell.stderr = message } else { shell.stdout = message }
        let error = await shell.failure(.combo(modifiers: [224], key: 4))
        #expect(error?.localizedDescription.contains("Unknown command") == true)
        #expect(shell.calls.count == 2)
    }

    @Test("Cancellation between keys reports the completed prefix")
    func cancelledSequence() async {
        await Task {
            let shell = Shell()
            shell.cancelAt = 1
            let error = await shell.failure(.sequence([4, 5], delay: 1))
            #expect(shell.calls == [["input", "keyevent", "29"]])
            #expect((error as? CodeProviding)?.code == "outcome_unknown")
            #expect(error?.localizedDescription.contains("1 of 2") == true)
        }.value
    }

    @Test("Do not replay a prefix or continue after uncertain delivery")
    func partial() async {
        let shell = Shell()
        shell.failureAt = 2
        let error = await shell.failure(.sequence([4, 5, 6], delay: 0.001))
        #expect(shell.calls == [["input", "keyevent", "29"], ["input", "keyevent", "30"]])
        #expect((error as? CodeProviding)?.code == "outcome_unknown")
        #expect(error?.localizedDescription.contains("1 of 3") == true)
    }
}
