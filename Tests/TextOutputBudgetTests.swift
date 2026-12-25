// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
import Foundation
import iOSSimBackend
import SimUseCore
import Testing

struct TextOutputBudgetTests {
    @Test func ui() throws {
        let url = try #require(Bundle.module.url(
            forResource: "Fixtures/list-detection/friends-tab-synthetic", withExtension: "json"
        ))
        let tree = try JSONDecoder().decode([AccessibilityElement].self, from: Data(contentsOf: url))
        let outline = OutlineFormatter.render(tree: tree)
        let output = DescribeUI().format(.init(
            platform: "ios", raw: nil, outline: outline.text, entries: outline.entries, lists: outline.lists,
            screen: outline.screen, appLabel: outline.appLabel, appPackage: "com.example.app"
        ))
        #expect(outline.lists.first?.cellCount == 3)
        #expect(output.stdout.contains("one dog"))
        checkBudget(output, baseline: """
        App: LINE Dev  402x874

        [Group  "Banner"]
          @1  Button  "banner ch mute"  (372,160 17x17)
          @2  Button  "IAS検証-複数AD-SmartCH"  (18,185 166x18)
          @3  Button  "banner ch more"  (372,232 17x17)
          @8  StaticText  "トークタブが新しくなりました！"  (132,684 183x16)
          @9  StaticText  "後で見る"  (225,707 49x16)

        [Group  "FriendsList"]
          @4 #1  GenericElement  "友だち追加,友だちを追加してトークを始めよう。"  (0,321 402x68)
          @5 #2  Button  "ccc"  (0,389 402x68)
          @6 #3  Button  "one dog"  (0,457 402x68)

        [Group  "ScatteredCTAs"]
          @7  Button  "カレンダーを見る"  (289,580 97x16)
          @10  StaticText  "アルバムをまとめて見る"  (137,817 134x16)

        """)
    }

    @Test func tapWithoutChanges() {
        var result = Tap.ExecutionResult(x: 120, y: 240)
        result.settle = ActionObservation(outcome: .noChange, seconds: 1, reads: 5, aliasesUsable: true)
        let output = Tap().format(result)
        #expect(output.stdout.contains("sent, no change"))
        checkBudget(output, baseline: """
        ✓ Tap at (120.0, 240.0) completed successfully
        sent, no change compared with your last read, settled after 1.00s. \
        This does not prove that the action had no effect. \
        On the same page, wait for the expected label: \
        `sim-use wait --label '<expected label>' --device <id> && sim-use ui --device <id>`. \
        For a page change, wait instead for a label found only on the old page to disappear: \
        `sim-use wait --label '<old label>' --absent --device <id> && sim-use ui --device <id>`.

        """)
    }

    @Test func tapWithChanges() {
        var result = Tap.ExecutionResult(x: 120, y: 240)
        result.settle = ActionObservation(
            outcome: .changed, seconds: 0.5, reads: 3, added: 1, lines: ["+ @2 Button Save"], aliasesUsable: true
        )
        let output = Tap().format(result)
        #expect(output.stdout.contains("+ @2 Button Save"))
        checkBudget(output, baseline: """
        ✓ Tap at (120.0, 240.0) completed successfully
        sent, changed: +1 compared with your last read, settled after 0.50s
        + @2 Button Save
        Your earlier @N still name the same elements; new elements have new numbers.

        """)
    }

    @Test func ambiguousLabel() async throws {
        let result = try await #require(
            processExitsWith: .exitCode(1), observing: [\.standardErrorContent, \.standardOutputContent]
        ) {
            var command = AmbiguousLabel()
            try await command.run()
        }
        let error = String(decoding: result.standardErrorContent, as: UTF8.self)
        #expect(result.standardOutputContent.isEmpty)
        #expect(error.hasPrefix("Error: ") && error.contains("\nHint: "))
        #expect(error.contains("'Save' [Button]"))
        checkBudget(CommandOutput(stderr: error), baseline: """
        Error: Multiple (2) accessibility elements matched --label 'Save'. None of the matches has an AXUniqueId. \
        Run `sim-use ui --device <UDID>` to check the screen, \
        then add --element-type or --frame to narrow the match. \
        Use coordinates (tap -x/-y) only if you can verify the target's position.
        Hint: pattern=--label 'Save'; matches (2): 'Save' [Button], 'Save' [Button]

        """)
    }
}

// Exercise the same stderr framing and exit path as a real command, without resolving a device.
private struct AmbiguousLabel: SimUseExecutableCommand {
    var jsonOutput: Bool { false }

    func execute() async throws -> String {
        let data = Data(#"""
        [
          {"type":"Button","AXLabel":"Save","frame":{"x":0,"y":20,"width":80,"height":44}},
          {"type":"Button","AXLabel":"Save","frame":{"x":0,"y":80,"width":80,"height":44}}
        ]
        """#.utf8)
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: data)
        _ = try AccessibilityTargetResolver.resolveCenterPoint(roots: roots, query: .label("Save"))
        return ""
    }

    func format(_ result: String) -> CommandOutput { .empty }
}

// The baseline includes the final newline. Shorter output is fine; never update it automatically.
private func checkBudget(_ output: CommandOutput, baseline: String, sourceLocation: SourceLocation = #_sourceLocation) {
    let actual = output.stdout + output.stderr
    let size = actual.utf8.count
    let limit = baseline.utf8.count
    #expect(size <= limit, """
        Output grew by \(size - limit) B (\(limit) → \(size) B).
        To raise the limit, include the old limit, the new limit and the reason in the PR.
        Expected:
        \(baseline)Actual:
        \(actual)
        """, sourceLocation: sourceLocation)
}
