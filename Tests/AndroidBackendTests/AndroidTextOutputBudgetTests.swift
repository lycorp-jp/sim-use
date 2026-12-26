// SPDX-License-Identifier: Apache-2.0
import AndroidBackend
import Foundation
import SimUseCore
import Testing

struct AndroidTextOutputBudgetTests {
    @Test func ui() {
        let outline = AndroidOutlineRenderer.render(root: AndroidOutlineRendererTests.makeFixture())
        let output = AndroidDescribeUICommand().format(.init(
            platform: .android, raw: nil, outline: outline.text, entries: outline.entries, lists: outline.lists,
            screen: outline.screen, appLabel: outline.appLabel, appPackage: "com.example.app"
        ))
        #expect(outline.lists.first?.cellCount == 2)
        #expect(output.stdout.contains("Alice"))
        checkBudget(output, baseline: """
        App: LINE  1080x1920

        [NavBar  "Chats"]
          @1  TextView  "Friends"  :title:  (40,40 460x80)

        [TabBar  "Bottom navigation"]
          @2  Button  "Home"  #home_tab  :home_tab:  (0,1800 540x120)  selected
          @3  Button  "Chats"  #chats_tab  :chats_tab:  (540,1800 540x120)

        [Content  y=280..1640]
          @4  List  ""  :chat_list:  (0,200 1080x1500)
          @5 #1  FrameLayout  "Alice"  :chatroom_cell:  (0,200 1080x200)
          @6 #2  FrameLayout  "Bob"  :chatroom_cell:  (0,400 1080x200)

        """)
    }

    /// The hint costs one empty line and one line, and only when there is more.
    @Test func uiWithMoreBelow() {
        let row = ElementNode(
            resourceId: "", package: "com.example.app", className: "android.widget.TextView", text: "Alice",
            contentDescription: "", boundsInScreen: .init(left: 0, top: 300, right: 1080, bottom: 500)
        )
        let list = ElementNode(
            resourceId: "", package: "com.example.app", className: "android.widget.ListView", text: "",
            contentDescription: "", boundsInScreen: .init(left: 0, top: 0, right: 1080, bottom: 1920),
            scrollable: true, scrollActions: ["forward", "down"], children: [row]
        )
        let outline = AndroidOutlineRenderer.render(root: ElementNode(
            resourceId: "", package: "com.example.app", className: "android.widget.FrameLayout", text: "",
            contentDescription: "LINE", boundsInScreen: .init(left: 0, top: 0, right: 1080, bottom: 1920), children: [list]
        ))
        #expect(outline.text.contains("More below"))
        checkBudget(.raw(outline.text), baseline: """
        App: LINE  1080x1920

        [Content  y=280..1640]
          @1  List  ""  (0,0 1080x1920)
          @2 #1  TextView  "Alice"  (0,300 1080x200)

        More below: `sim-use scroll down`.

        """)
    }

    private func settings(
        subtitle: String = "Default apps", extra: [ElementNode] = [],
        overlay: Bool = false, web: Bool = false, content: [ElementNode]? = nil
    ) -> ElementNode {
        func node(_ role: String, _ label: String, _ y: Int, _ height: Int,
                  id: String = "", clickable: Bool = false, children: [ElementNode] = []) -> ElementNode {
            ElementNode(
                resourceId: id, package: "Settings", className: "android.widget." + role,
                text: label, contentDescription: "",
                boundsInScreen: .init(left: 0, top: y, right: 1080, bottom: y + height),
                clickable: clickable, children: children
            )
        }
        let labels = content ?? [
            node("TextView", "Apps", 420, 50, id: "android:id/title"),
            node("ImageView", "", 480, 40, id: "android:id/icon"),
            node("TextView", subtitle, 530, 50)
        ]
        let row = node("LinearLayout", "", 400, 200, id: "app:id/apps", clickable: true,
                       children: labels + (overlay ? [] : extra))
        let list = node("ListView", "", 300, 600, children: [
            row, node("LinearLayout", "Sound", 600, 200, clickable: true)
        ])
        return ElementNode(
            resourceId: "", package: "Settings",
            className: web ? "android.webkit.WebView" : "android.widget.FrameLayout",
            text: "", contentDescription: "",
            boundsInScreen: .init(left: 0, top: 0, right: 1080, bottom: 2400),
            children: [list] + (overlay ? extra : [])
        )
    }

    @Test func compactListRowsKeepOriginalTargets() {
        let root = settings()
        let expanded = AndroidOutlineRenderer.render(root: root)
        let compact = AndroidOutlineRenderer.render(root: root, options: .init(compactListRows: true))
        #expect(expanded.text.contains("@2  TextView  \"Apps\"  :title:"))
        #expect(compact.entries == expanded.entries)
        #expect(compact.lists == expanded.lists)
        #expect(compact.entries.map(\.label) == ["", "Apps", "", "Default apps", "Sound"])
        let expected = """
        App: Settings  1080x2400

        [Content  y=280..2120]
          @1 #1  LinearLayout  "Apps" "Default apps"  :apps:  (0,400 1080x200)
          @5 #2  LinearLayout  "Sound"  (0,600 1080x200)

        """
        #expect(compact.text == expected)
        checkBudget(CommandOutput(stdout: compact.text), baseline: expected)
    }

    @Test func longPressOnOmittedContainerKeepsLabelsSeparate() {
        func render(longClickable: Bool) -> Outline {
            // A thin layout is omitted even when it handles long presses.
            let bounds = ElementNode.Rect(left: 0, top: 420, right: 1080, bottom: 480)
            let labels = ["Apps", "Default apps"].enumerated().map { i, text in
                ElementNode(
                    resourceId: "", package: "Settings", className: "android.widget.TextView",
                    text: text, contentDescription: "",
                    boundsInScreen: .init(left: 0, top: 420 + i * 30, right: 1080, bottom: 450 + i * 30)
                )
            }
            let inner = ElementNode(
                resourceId: "", package: "Settings", className: "android.widget.LinearLayout",
                text: "", contentDescription: "", boundsInScreen: bounds,
                longClickable: longClickable, children: labels
            )
            let outer = ElementNode(
                resourceId: "", package: "Settings", className: "android.widget.FrameLayout",
                text: "", contentDescription: "", boundsInScreen: bounds, children: [inner]
            )
            return AndroidOutlineRenderer.render(root: settings(content: [outer]), options: .init(compactListRows: true))
        }

        let passive = render(longClickable: false)
        let active = render(longClickable: true)
        #expect(passive.entries == active.entries)
        #expect(active.entries.map(\.label) == ["", "Apps", "Default apps", "Sound"])
        #expect(passive.text.contains(#"@1 #1  LinearLayout  "Apps" "Default apps""#))
        #expect(active.text.contains(#"@2  TextView  "Apps""#))
        #expect(active.text.contains(#"@3  TextView  "Default apps""#))
    }

    @Test func ambiguousOrInteractiveRowsStayExpanded() {
        func child(_ role: String, clickable: Bool = false, selected: Bool = false,
                   focusable: Bool = false, hint: String? = nil) -> ElementNode {
            ElementNode(
                resourceId: "", package: "Settings", className: "android.widget." + role,
                text: "More", contentDescription: "", hintText: hint,
                boundsInScreen: .init(left: 800, top: 450, right: 950, bottom: 520),
                clickable: clickable, focusable: focusable, selected: selected
            )
        }
        let roots = [
            settings(web: true),
            settings(subtitle: "Quoted \"label\""),
            settings(subtitle: String(repeating: "a", count: 61)),
            settings(extra: [child("TextView")], overlay: true),
            settings(extra: [child("TextView", selected: true)]),
            settings(extra: [child("TextView", focusable: true)]),
            settings(extra: [child("TextView", hint: "Hint")]),
            settings(extra: [child("TextView", clickable: true)]),
            settings(extra: [child("Switch")]),
            settings(extra: [child("Button")]),
            settings(extra: [child("EditText")])
        ]
        for root in roots {
            let expanded = AndroidOutlineRenderer.render(root: root)
            let compact = AndroidOutlineRenderer.render(root: root, options: .init(compactListRows: true))
            #expect(compact == expanded)
        }
    }

    @Test func tapWithoutChanges() {
        var result = AndroidTapCommand.ExecutionResult(x: 120, y: 240, description: "Save")
        result.settle = ActionObservation(outcome: .noChange, seconds: 1, reads: 5, aliasesUsable: true)
        let output = AndroidTapCommand().format(result)
        #expect(output.stdout.contains("sent, no change"))
        checkBudget(output, baseline: """
        ✓ Tap at (120, 240) completed successfully
        sent, no change compared with your last read, settled after 1.00s. \
        This does not prove that the action had no effect. \
        On the same page, wait for the expected label: \
        `sim-use wait --label '<expected label>' --device <id> && sim-use ui --device <id>`. \
        For a page change, wait instead for a label found only on the old page to disappear: \
        `sim-use wait --label '<old label>' --absent --device <id> && sim-use ui --device <id>`.
        tap at (120, 240) [Save]

        """)
    }

    @Test func tapWithChanges() {
        var result = AndroidTapCommand.ExecutionResult(x: 120, y: 240, description: "Save")
        result.settle = ActionObservation(
            outcome: .changed, seconds: 0.5, reads: 3, added: 1, lines: ["+ @2 Button Save"], aliasesUsable: true
        )
        let output = AndroidTapCommand().format(result)
        #expect(output.stdout.contains("+ @2 Button Save"))
        checkBudget(output, baseline: """
        ✓ Tap at (120, 240) completed successfully
        sent, changed: +1 compared with your last read, settled after 0.50s
        + @2 Button Save
        Your earlier @N still name the same elements; new elements have new numbers.
        tap at (120, 240) [Save]

        """)
    }

    @Test func missingID() async throws {
        let result = try await #require(
            processExitsWith: .exitCode(1), observing: [\.standardErrorContent, \.standardOutputContent]
        ) {
            var command = MissingID()
            try await command.run()
        }
        let error = String(decoding: result.standardErrorContent, as: UTF8.self)
        #expect(result.standardOutputContent.isEmpty)
        #expect(error.hasPrefix("Error: ") && error.contains("\nHint: "))
        #expect(error.contains("chat_list"))
        checkBudget(CommandOutput(stderr: error), baseline: """
        Error: No matching element found for selector --id 'missing'. \
        Run `sim-use ui --device <serial>` to check current labels and IDs. \
        If a visible control is missing, run `sim-use screenshot --device <serial>`.
        Hint: pattern=--id 'missing'; ids (5): 'title', 'home_tab', 'chats_tab', 'chat_list', 'chatroom_cell'

        """)
    }
}

// Exercise the same stderr framing and exit path as a real command, without resolving a device.
private struct MissingID: SimUseExecutableCommand {
    var jsonOutput: Bool { false }

    func execute() async throws -> String {
        let outline = AndroidOutlineRenderer.render(root: AndroidOutlineRendererTests.makeFixture())
        _ = try AndroidSelectorResolver.resolve(selector: AndroidSelector(id: "missing"), entries: outline.entries)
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
