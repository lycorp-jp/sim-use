// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import iOSSimBackend

@Suite("Paste edit-menu matching")
struct PasteEditMenuTests {
    private func element(_ label: String, type: String = "Button", enabled: Bool = true, width: Double = 70, id: String? = nil, x: Double = 20) throws -> AccessibilityElement {
        let identifier = id.map { "\"\($0)\"" } ?? "null"
        return try JSONDecoder().decode(AccessibilityElement.self, from: Data("""
        {"type":"\(type)","AXLabel":"\(label)","AXUniqueId":\(identifier),"enabled":\(enabled),"frame":{"x":\(x),"y":100,"width":\(width),"height":40}}
        """.utf8))
    }

    @Test("An existing app Paste control is not a new menu item")
    func excludesAppControl() throws {
        let roots = [try element("Paste")]
        let baseline = PasteEditMenu.items(in: roots)
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: baseline) == nil)
        #expect(!PasteEditMenu.isPresented(in: roots))
    }

    @Test("An app's identified Paste control remains excluded after layout changes")
    func excludesMovedAppControl() throws {
        let baseline = PasteEditMenu.items(in: [try element("Paste", id: "app-paste")])
        let moved = [try element("Paste", id: "app-paste", x: 90)]
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: moved, excluding: baseline) == nil)
    }

    @Test("Empty identifiers do not make unrelated controls identical")
    func emptyIdentifiersUseGeometry() throws {
        let baseline = PasteEditMenu.items(in: [try element("Paste", id: "", x: 20)])
        let roots = [try element("Paste", type: "MenuItem", id: "", x: 100)]
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: baseline)?.frame.minX == 100)
    }

    @Test("Disabled, empty and non-menu roles cannot be tapped")
    func excludesInvalidTargets() throws {
        for target in [try element("Paste", type: "MenuItem", enabled: false), try element("Paste", type: "MenuItem", width: 0), try element("Paste", type: "TextField")] {
            #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: [target], excluding: []) == nil)
        }
    }

    @Test("Localized menu items work", arguments: ["Paste", "粘贴", "ペースト", "Coller", "Вставить", "Colar"])
    func localization(label: String) throws {
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: [try element(label, type: "MenuItem")], excluding: [])?.label == label)
    }

    @Test("Visible AX items must remain stable for the interaction window")
    func readinessWindow() {
        let start = ContinuousClock.now
        let paste = PasteEditMenu.Item(label: "Paste", frame: CGRect(x: 20, y: 100, width: 70, height: 40))
        var readiness = PasteEditMenu.Readiness()
        func observe(_ items: [PasteEditMenu.Item], after duration: Duration) -> Bool {
            readiness.observe(items, at: start.advanced(by: duration), selectAllMustDisappear: false)
        }
        #expect(!observe([paste], after: .zero))
        #expect(!observe([paste], after: .milliseconds(999)))
        #expect(observe([paste], after: .seconds(1)))
        #expect(!observe([], after: .seconds(2)))
        #expect(!observe([paste], after: .seconds(3)))
        let moved = PasteEditMenu.Item(label: "Paste", frame: paste.frame.offsetBy(dx: 20, dy: 0))
        #expect(!observe([moved], after: .seconds(4)))
        #expect(observe([moved], after: .seconds(5)))
    }

    @Test("The old Select All menu is not a ready replacement menu")
    func replacementReadiness() {
        let start = ContinuousClock.now
        let paste = PasteEditMenu.Item(label: "Paste", frame: CGRect(x: 20, y: 100, width: 70, height: 40))
        let all = PasteEditMenu.Item(label: "Select All", frame: paste.frame.offsetBy(dx: 70, dy: 0))
        var readiness = PasteEditMenu.Readiness()
        func observe(_ items: [PasteEditMenu.Item], after duration: Duration) -> Bool {
            readiness.observe(items, at: start.advanced(by: duration), selectAllMustDisappear: true)
        }
        #expect(!observe([paste, all], after: .zero))
        #expect(!observe([paste, all], after: .seconds(2)))
        #expect(!observe([paste], after: .seconds(3)))
        #expect(observe([paste], after: .seconds(4)))
    }

    @Test("App controls outside a native menu are not menu actions", arguments: ["Paste", "Copy"])
    func nativeMenuExcludesAppControls(nativeLabel: String) throws {
        let menu = try JSONDecoder().decode(AccessibilityElement.self, from: Data("""
        {"type":"Menu","children":[{"type":"MenuItem","AXLabel":"\(nativeLabel)","frame":{"x":100,"y":200,"width":70,"height":40}}]}
        """.utf8))
        let roots = [try element("Paste", id: "app-paste-button"), menu]
        let match = PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: [])
        if nativeLabel == "Paste" {
            #expect(match?.frame.minX == 100)
            #expect(match?.identifier == nil)
        } else {
            #expect(match == nil)
        }
    }

    @Test("Modal menu action groups exclude app controls and refuse ambiguous groups", arguments: ["Paste", "Copy", "Copiar", "Скопировать"])
    func modalMenuExcludesAppControls(nativeLabel: String) throws {
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":400,"height":800},"children":[
          {"type":"Button","AXLabel":"Paste","AXUniqueId":"app-paste-button","frame":{"x":20,"y":60,"width":70,"height":40}},
          {"type":"Group","children":[{"type":"Button","AXLabel":"\(nativeLabel)","frame":{"x":100,"y":200,"width":70,"height":40}}]},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":400,"height":800}}
        ]}]
        """.utf8))
        let match = PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: [])
        #expect(PasteEditMenu.isPresented(in: roots))
        if nativeLabel == "Paste" {
            #expect(match?.frame.minX == 100)
        } else {
            #expect(match == nil)
        }
        let app = try JSONDecoder().decode(AccessibilityElement.self, from: Data("""
        {"type":"Group","children":[{"type":"Button","AXLabel":"Paste","frame":{"x":20,"y":60,"width":70,"height":40}}]}
        """.utf8))
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots + [app], excluding: []) == nil)
        #expect(PasteEditMenu.dismissalTarget(in: roots + [app]) == nil)
    }

    @Test("A full-screen app button is not a menu during replacement or retargeting preparation", arguments: [false, true])
    @MainActor
    func ordinaryFullScreenButtonDoesNotDismiss(groupedCaption: Bool) async throws {
        let caption = """
        {"type":"TextField","AXUniqueId":"caption","AXValue":"Existing caption","traits":["TextEntry","IsEditing"],"frame":{"x":40,"y":100,"width":300,"height":40}}
        """
        let field = groupedCaption ? "{\"type\":\"Group\",\"children\":[\(caption)]}" : caption
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":400,"height":800},"children":[
          {"type":"Button","AXLabel":"Preview","frame":{"x":0,"y":0,"width":400,"height":800}},
          \(field)
        ]}]
        """.utf8))
        #expect(!PasteEditMenu.isPresented(in: roots))
        #expect(PasteEditMenu.dismissalTarget(in: roots) == nil)
        var instant = ContinuousClock.now
        var dismissalCount = 0
        let prepared = try? await PasteEditMenu.prepare(
            fetch: { roots }, dismiss: { _ in dismissalCount += 1 }, timeout: 1,
            now: { instant }, sleep: { instant = instant.advanced(by: .milliseconds(120)) }
        )
        #expect(dismissalCount == 0)
        #expect(prepared?.count == roots.count)
    }

    @Test("Ordinary editor Copy and Paste groups stay in the app baseline without dismissal", arguments: ["Copy", "Paste"])
    @MainActor
    func ordinaryEditingToolbarIsNotMenu(label: String) async throws {
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":400,"height":800},"children":[
          {"type":"Button","AXLabel":"Preview","frame":{"x":0,"y":0,"width":400,"height":800}},
          {"type":"TextField","AXValue":"Existing caption","traits":["TextEntry","IsEditing"],"frame":{"x":40,"y":100,"width":300,"height":40}},
          {"type":"Group","children":[{"type":"Button","AXLabel":"\(label)","frame":{"x":290,"y":60,"width":70,"height":40}}]}
        ]}]
        """.utf8))
        let existingMenu = PasteEditMenu.isPresented(in: roots)
        let existingActions = existingMenu ? PasteEditMenu.actionItems(in: roots, excluding: []) : []
        let baseline = PasteEditMenu.items(in: roots).filter { !existingActions.contains($0) }
        #expect(!existingMenu)
        #expect(baseline == PasteEditMenu.items(in: roots))
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: baseline) == nil)
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).isEmpty)
        #expect(PasteEditMenu.dismissalTarget(in: roots) == nil)
        var instant = ContinuousClock.now
        var dismissalCount = 0
        let prepared = try? await PasteEditMenu.prepare(
            fetch: { roots }, dismiss: { _ in dismissalCount += 1 }, timeout: 1,
            now: { instant }, sleep: { instant = instant.advanced(by: .milliseconds(120)) }
        )
        #expect(dismissalCount == 0)
        #expect(prepared?.count == roots.count)
    }

    @Test("A newly visible unscoped app Paste button is not a native action")
    func unscopedAppActionIsRefused() throws {
        #expect(PasteEditMenu.actionItems(in: [try element("Paste")], excluding: []).isEmpty)
    }

    @Test("A generic app group or non-action editing label does not establish a native menu", arguments: ["Button", "StaticText"])
    func unrelatedActionGroupIsNotMenu(type: String) throws {
        let label = type == "Button" ? "Save caption" : "Copy"
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":400,"height":800},"children":[
          {"type":"Button","AXLabel":"Preview","frame":{"x":0,"y":0,"width":400,"height":800}},
          {"type":"Group","children":[{"type":"\(type)","AXLabel":"\(label)","frame":{"x":40,"y":600,"width":300,"height":40}}]}
        ]}]
        """.utf8))
        #expect(!PasteEditMenu.isPresented(in: roots))
        #expect(PasteEditMenu.dismissalTarget(in: roots) == nil)
    }

    @Test("Unverified or ambiguous modal trees refuse before any dismissal", arguments: [
        "unknown-backdrop", "cross-container", "editor-conflict", "multiple-groups", "multiple-containers",
    ])
    @MainActor
    func unverifiedModalRefusesGestures(scenario: String) async throws {
        let group = """
        {"type":"Group","children":[{"type":"Button","AXLabel":"Paste","frame":{"x":100,"y":200,"width":70,"height":40}}]}
        """
        let label = scenario == "unknown-backdrop" ? "Unknown dismissal" : "Dismiss context menu"
        let backdrop = """
        {"type":"Button","AXLabel":"\(label)","frame":{"x":0,"y":0,"width":400,"height":800}}
        """
        let editor = """
        {"type":"TextField","traits":["TextEntry","IsEditing"],"frame":{"x":40,"y":100,"width":300,"height":40}}
        """
        func container(_ children: String, type: String = "Application") -> String {
            """
            {"type":"\(type)","frame":{"x":0,"y":0,"width":400,"height":800},"children":[\(children)]}
            """
        }
        let json: String
        switch scenario {
        case "cross-container": json = "[\(container(backdrop)),\(container(group, type: "Window"))]"
        case "editor-conflict": json = "[\(container("\(group),\(backdrop),\(editor)"))]"
        case "multiple-groups": json = "[\(container("\(group),\(group),\(backdrop)"))]"
        case "multiple-containers": json = "[\(container("\(group),\(backdrop)")),\(container("\(group),\(backdrop)"))]"
        default: json = "[\(container("\(group),\(backdrop)"))]"
        }
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data(json.utf8))
        #expect(throws: (any Error).self) { try PasteEditMenu.validatePresentation(in: roots) }
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).isEmpty)
        #expect(PasteEditMenu.dismissalTarget(in: roots) == nil)
        var dismissalCount = 0
        await #expect(throws: (any Error).self) {
            try await PasteEditMenu.prepare(fetch: { roots }, dismiss: { _ in dismissalCount += 1 }, timeout: 1)
        }
        #expect(dismissalCount == 0)
    }

    /// The modal edit menu on a Mac with macOS 27.2 (iPhone 17 Pro, iOS 27.2):
    /// no group around the actions, and the keys of the keyboard below the screen.
    private func ungroupedModal(backdrop: String = "Dismiss context menu", extra: String = "") throws -> [AccessibilityElement] {
        try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","AXLabel":"SimUsePlayground","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Button","AXLabel":"Paste","traits":["Button","Scrollable"],"frame":{"x":144,"y":270.33,"width":234,"height":77}},
          {"type":"Button","AXLabel":"AutoFill","traits":["Button","Scrollable"],"frame":{"x":136,"y":358.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"q","traits":["PlaysSound","KeyboardKey","Scrollable"],"frame":{"x":4.67,"y":898,"width":39.33,"height":54}},
          {"type":"Button","AXLabel":"return","AXUniqueId":"Return","traits":["Scrollable","PlaysSound","Button","KeyboardKey"],"frame":{"x":300.67,"y":1060,"width":99,"height":54}}\(extra),
          {"type":"Button","AXLabel":"\(backdrop)","traits":["Button","Scrollable"],"frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
    }

    @Test("A modal menu without a group around its actions is a menu")
    func ungroupedModalMenu() throws {
        let roots = try ungroupedModal()
        try PasteEditMenu.validatePresentation(in: roots)
        #expect(PasteEditMenu.isPresented(in: roots))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).map(\.label) == ["Paste", "AutoFill"])
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: [])?.frame.minX == 144)
        let dismissal = try #require(PasteEditMenu.dismissalTarget(in: roots))
        #expect(!CGRect(x: 136, y: 270, width: 250, height: 131).contains(CGPoint(x: dismissal.frame.midX, y: dismissal.frame.midY)))
    }

    @Test("A modal menu with a group stays a menu next to the keys of the keyboard")
    func groupedModalMenuWithKeys() throws {
        // macOS 27.0.1, iPhone 17 Pro, iOS 27.2. The group is as high as the screen.
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","AXLabel":"SimUsePlayground","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Group","traits":["Scrollable","TextOperationsAvailable"],"frame":{"x":136,"y":270.33,"width":250,"height":874},"children":[
            {"type":"Button","AXLabel":"Paste","traits":["Button","Scrollable","TextOperationsAvailable"],"frame":{"x":144,"y":270.33,"width":234,"height":77}},
            {"type":"Button","AXLabel":"AutoFill","traits":["Button","Scrollable","TextOperationsAvailable"],"frame":{"x":136,"y":358.33,"width":250,"height":42}}
          ]},
          {"type":"Button","AXLabel":"q","traits":["PlaysSound","Scrollable","KeyboardKey"],"frame":{"x":4.67,"y":898,"width":39.33,"height":54}},
          {"type":"Button","AXLabel":"return","AXUniqueId":"Return","traits":["PlaysSound","Scrollable","Button","KeyboardKey"],"frame":{"x":300.67,"y":1060,"width":99,"height":54}},
          {"type":"Button","AXLabel":"Dismiss context menu","traits":["Button","Scrollable","TextOperationsAvailable"],"frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
        try PasteEditMenu.validatePresentation(in: roots)
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).map(\.label) == ["Paste", "AutoFill"])
    }

    @Test("Actions without a group need the native backdrop")
    func ungroupedModalNeedsNativeBackdrop() throws {
        let roots = try ungroupedModal(backdrop: "Preview")
        #expect(!PasteEditMenu.isPresented(in: roots))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).isEmpty)
    }

    @Test("A control of the app next to actions without a group is not an action")
    func ungroupedModalExcludesAppControls() throws {
        let identified = """
        ,{"type":"Button","AXLabel":"Paste","AXUniqueId":"app-paste-button","frame":{"x":20,"y":60,"width":70,"height":40}}
        """
        let roots = try ungroupedModal(extra: identified)
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).map(\.frame.minX) == [144, 136])
        // A control of the app without an identifier is in the baseline that was read before the menu.
        let unidentified = """
        ,{"type":"Button","AXLabel":"Paste","frame":{"x":20,"y":60,"width":70,"height":40}}
        """
        let withApp = try ungroupedModal(extra: unidentified)
        let baseline = [PasteEditMenu.Item(label: "Paste", frame: CGRect(x: 20, y: 60, width: 70, height: 40))]
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: withApp, excluding: baseline)?.frame.minX == 144)
    }

    @Test("A menu without a group can have a row of buttons above its list")
    func ungroupedModalWithRow() throws {
        // The menu of a field with text: macOS 27.2, iPhone 17 Pro, iOS 27.2.
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Button","AXLabel":"Paste","frame":{"x":144,"y":270.33,"width":78,"height":77}},
          {"type":"Button","AXLabel":"Select","frame":{"x":222,"y":270.33,"width":78,"height":77}},
          {"type":"Button","AXLabel":"Select All","frame":{"x":300,"y":270.33,"width":78,"height":77}},
          {"type":"Button","AXLabel":"AutoFill","frame":{"x":136,"y":358.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).map(\.label) == ["Paste", "Select", "Select All", "AutoFill"])
        #expect(PasteEditMenu.item(labels: PasteEditMenu.selectAllLabels, in: roots, excluding: [])?.frame.minX == 300)
    }

    @Test("A row with an identifier leaves a gap in a menu without a group")
    func ungroupedModalWithIdentifiedRow() throws {
        // The menu of a selection: macOS 27.2, iPhone 17 Pro, iOS 27.2.
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Button","AXLabel":"Cut","frame":{"x":144,"y":270.33,"width":78,"height":77}},
          {"type":"Button","AXLabel":"Copy","frame":{"x":222,"y":270.33,"width":78,"height":77}},
          {"type":"Button","AXLabel":"Paste","frame":{"x":300,"y":270.33,"width":78,"height":77}},
          {"type":"Button","AXLabel":"AutoFill","frame":{"x":136,"y":358.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Look Up","frame":{"x":136,"y":421.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Translate","frame":{"x":136,"y":463.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Search Web","AXUniqueId":"dd-search-web","frame":{"x":136,"y":505.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Share…","frame":{"x":136,"y":568.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: [])?.frame.minX == 300)
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).count == 7)
    }

    @Test("Only a row with an identifier explains a gap in a menu without a group", arguments: [true, false])
    func ungroupedModalGapNeedsRow(withRow: Bool) throws {
        let row = withRow ? """
        {"type":"Button","AXLabel":"Search Web","AXUniqueId":"dd-search-web","frame":{"x":136,"y":295.33,"width":250,"height":42}},
        """ : ""
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Button","AXLabel":"Paste","frame":{"x":136,"y":253.33,"width":250,"height":42}},
          \(row)
          {"type":"Button","AXLabel":"AutoFill","frame":{"x":136,"y":358.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).map(\.label) == (withRow ? ["Paste", "AutoFill"] : []))
    }

    @Test("A row that does not close the gap ends the search", arguments: [1.0, 0.0])
    func ungroupedModalGapSearchEnds(height: Double) throws {
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Button","AXLabel":"Paste","frame":{"x":136,"y":253.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Search Web","AXUniqueId":"dd-search-web","frame":{"x":136,"y":294.33,"width":250,"height":\(height)}},
          {"type":"Button","AXLabel":"AutoFill","frame":{"x":136,"y":358.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).isEmpty)
    }

    @Test("A small button above a menu without a group is not its row", arguments: [63.0, 88.33, 20.0])
    func ungroupedModalRefusesNarrowRow(gap: Double) throws {
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Button","AXLabel":"Paste","frame":{"x":180,"y":\(358.33 - gap - 40),"width":70,"height":40}},
          {"type":"Button","AXLabel":"AutoFill","frame":{"x":136,"y":358.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).isEmpty)
    }

    @Test("A button of the app that appears with a menu without a group stops the paste", arguments: [true, false, nil])
    func ungroupedModalRefusesStrayButton(strayFirst: Bool?) throws {
        // nil: the menu has no Paste of its own, and the stray button is the only one.
        let stray = """
        {"type":"Button","AXLabel":"Paste","frame":{"x":20,"y":60,"width":70,"height":40}}
        """
        let native = """
        {"type":"Button","AXLabel":"Paste","frame":{"x":144,"y":270.33,"width":234,"height":77}}
        """
        let actions = strayFirst == nil ? [stray] : strayFirst == true ? [stray, native] : [native, stray]
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          \(actions.joined(separator: ",")),
          {"type":"Button","AXLabel":"AutoFill","frame":{"x":136,"y":358.33,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).isEmpty)
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: []) == nil)
    }

    @Test("A label inside a button of a menu without a group is not an action")
    func ungroupedModalIgnoresDescendants() throws {
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Button","AXLabel":"Other","frame":{"x":144,"y":270,"width":234,"height":77},"children":[
            {"type":"Button","AXLabel":"Paste","AXUniqueId":"app-paste-button","frame":{"x":150,"y":280,"width":70,"height":40}}
          ]},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).isEmpty)
        #expect(PasteEditMenu.dismissalTarget(in: roots) == nil)
    }

    @Test("Buttons without an editing action next to the native backdrop are not a menu")
    func ungroupedModalNeedsEditingAction() throws {
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Button","AXLabel":"AutoFill","frame":{"x":136,"y":358,"width":250,"height":42}},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":402,"height":874}}
        ]}]
        """.utf8))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).isEmpty)
        #expect(PasteEditMenu.dismissalTarget(in: roots) == nil)
    }

    @Test("Localized native dismissal controls preserve Copy-only menus", arguments: [
        "Dismiss context menu", "Fechar menu contextual", "Закрыть контекстное меню",
        "コンテクストメニューを閉じる", "关闭关联菜单", "關閉特色選單",
        "Kontextmenü schließen", "Fermer le menu contextuel", "빠른 메뉴 닫기",
    ])
    func localizedModalDismissal(label: String) throws {
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":400,"height":800},"children":[
          {"type":"Group","children":[{"type":"Button","AXLabel":"Copy","frame":{"x":100,"y":200,"width":70,"height":40}}]},
          {"type":"Button","AXLabel":"\(label)","frame":{"x":0,"y":0,"width":400,"height":800}}
        ]}]
        """.utf8))
        try PasteEditMenu.validatePresentation(in: roots)
        #expect(PasteEditMenu.isPresented(in: roots))
        #expect(PasteEditMenu.dismissalTarget(in: roots) != nil)
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: []) == nil)
    }

    /// The tree after a long press in a web field: iPhone 17 Pro, iOS 26.5.
    private func callout(traits: String = "\"MenuItem\",\"TextOperationsAvailable\"") throws -> [AccessibilityElement] {
        try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Group","children":[
            {"type":"StaticText","AXLabel":"Paste","traits":[\(traits)],"frame":{"x":65,"y":386,"width":70,"height":44}},
            {"type":"StaticText","AXLabel":"Select All","traits":[\(traits)],"frame":{"x":211,"y":386,"width":96,"height":44}}
          ]},
          {"type":"TextField","AXLabel":"Message","AXValue":"","traits":["WebContent","TextEntry","IsEditing"],"frame":{"x":31,"y":439,"width":162,"height":32}}
        ]}]
        """.utf8))
    }

    /// iOS 27 puts the items directly in the application.
    private func ungroupedCallout(secondRow: Bool = false, traits: String = "\"MenuItem\"") throws -> [AccessibilityElement] {
        try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","AXLabel":"Safari","frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"StaticText","AXLabel":"粘贴","traits":[\(traits)],"frame":{"x":20.000000000000004,"y":266,"width":62,"height":44}},
          {"type":"StaticText","AXLabel":"选择","traits":[\(traits)],"frame":{"x":82,"y":266,"width":62,"height":44}},
          {"type":"StaticText","AXLabel":"全选","traits":[\(traits)],"frame":{"x":144,"y":\(secondRow ? 400 : 266),"width":62,"height":44}},
          {"type":"Group","AXLabel":"工具栏","AXUniqueId":"Toolbar","frame":{"x":0,"y":816,"width":402,"height":48}}
        ]}]
        """.utf8))
    }

    @Test("Callout items without a group are a menu only for a web field")
    func ungroupedCalloutIsMenu() throws {
        let roots = try ungroupedCallout()
        #expect(!PasteEditMenu.isPresented(in: roots))
        #expect(PasteEditMenu.isPresented(in: roots, web: true))
        #expect(PasteEditMenu.baseline(in: roots, web: true).isEmpty)
        #expect(PasteEditMenu.actionItems(in: roots, excluding: [], web: true).map(\.label) == ["粘贴", "选择", "全选"])
        #expect(PasteEditMenu.pointsBesideCallout(in: roots).contains { CGRect(x: 8, y: 219, width: 370, height: 38).contains($0) })
        #expect(try !PasteEditMenu.isPresented(in: ungroupedCallout(traits: "\"MenuItem\",\"WebContent\""), web: true))
        #expect(try !PasteEditMenu.isPresented(in: ungroupedCallout(traits: "\"StaticText\""), web: true))
    }

    @Test("Callout items in two rows are never combined")
    func ungroupedCalloutsAreAmbiguous() throws {
        let roots = try ungroupedCallout(secondRow: true)
        #expect(PasteEditMenu.actionItems(in: roots, excluding: [], web: true).isEmpty)
        #expect(throws: (any Error).self) { try PasteEditMenu.validatePresentation(in: roots, web: true) }
    }

    @Test("The callout of a long press is a menu only for a web field")
    func calloutIsMenu() throws {
        let roots = try callout()
        try PasteEditMenu.validatePresentation(in: roots)
        #expect(!PasteEditMenu.isPresented(in: roots))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: []).isEmpty)
        #expect(PasteEditMenu.isPresented(in: roots, web: true))
        #expect(PasteEditMenu.baseline(in: roots, web: true).isEmpty)
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: [], web: true)?.frame.minX == 65)
        #expect(PasteEditMenu.item(labels: PasteEditMenu.selectAllLabels, in: roots, excluding: [], web: true)?.frame.minX == 211)
    }

    @Test("Web content and app text that look like a callout are not a native menu",
          arguments: ["\"MenuItem\",\"WebContent\"", "\"StaticText\""])
    func lookalikeCalloutIsNotMenu(traits: String) throws {
        let roots = try callout(traits: traits)
        #expect(!PasteEditMenu.isPresented(in: roots, web: true))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: [], web: true).isEmpty)
    }

    @Test("The points beside a callout find the field that the callout hides from the tree")
    func pointsBesideCallout() throws {
        let roots = try callout()
        let field = try #require(PasteEditMenu.focusedWebField(in: roots))
        let points = PasteEditMenu.pointsBesideCallout(in: roots)
        #expect(points.contains { field.contains($0) })
        #expect(points.allSatisfy { !CGRect(x: 65, y: 386, width: 242, height: 44).contains($0) })
        #expect(try PasteEditMenu.pointsBesideCallout(in: callout(traits: "\"StaticText\"")).isEmpty)
    }

    @Test("A press outside the focused web field never leads to a touch on that field")
    func pressOutsideFocusedField() throws {
        let fieldA = try #require(PasteEditMenu.focusedWebField(in: callout()))
        #expect(throws: (any Error).self) {
            try PasteEditMenu.touchPoint(in: fieldA, pressed: CGPoint(x: fieldA.midX, y: fieldA.maxY + 40))
        }
        let inside = CGPoint(x: fieldA.minX + 5, y: fieldA.midY)
        #expect(try PasteEditMenu.touchPoint(in: fieldA, pressed: inside) == inside)
        #expect(try PasteEditMenu.touchPoint(in: fieldA, pressed: nil) == CGPoint(x: fieldA.midX, y: fieldA.midY))
    }

    @Test("Actions of two callouts are never combined")
    func ambiguousCallouts() throws {
        func group(_ label: String, y: Int) -> String {
            """
            {"type":"Group","children":[{"type":"StaticText","AXLabel":"\(label)","traits":["MenuItem"],"frame":{"x":65,"y":\(y),"width":96,"height":44}}]}
            """
        }
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[\(group("Select All", y: 200)),\(group("Paste", y: 386))]}]
        """.utf8))
        #expect(PasteEditMenu.actionItems(in: roots, excluding: [], web: true).isEmpty)
        #expect(PasteEditMenu.pointsBesideCallout(in: roots).isEmpty)
        #expect(throws: (any Error).self) { try PasteEditMenu.validatePresentation(in: roots, web: true) }
    }

    @Test("A web editor without a verified frame must not fall back to the native menu key")
    func unplacedWebEditor() throws {
        let missing = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"TextField","traits":["TextEntry","IsEditing","WebContent"]}]
        """.utf8))
        #expect(throws: (any Error).self) { try PasteEditMenu.resolvedWebFrame(in: missing) }
        #expect(try PasteEditMenu.resolvedWebFrame(in: []) == nil)
        #expect(try PasteEditMenu.resolvedWebFrame(in: callout()) != nil)
    }

    @Test("A callout probe can recover an absent web field but cannot override a rejected one")
    @MainActor
    func calloutProbeRequiresAbsentEditor() async throws {
        let visible = try callout()
        let menu = try #require(visible.first?.children?.first)
        let hit = try #require(visible.first?.children?.last)
        let rejected = try JSONDecoder().decode(AccessibilityElement.self, from: Data("""
        {"type":"TextField","AXLabel":"Message","AXValue":"","traits":["WebContent","TextEntry","IsEditing"]}
        """.utf8))
        var queries: [AccessibilityPoint?] = []
        func fetch(_ point: AccessibilityPoint?) async throws -> [AccessibilityElement] {
            queries.append(point)
            return point == nil ? [menu] : [hit]
        }
        for roots in [[menu, rejected], [menu, hit, hit]] {
            await #expect(throws: (any Error).self) {
                _ = try await PasteEditMenu.resolveWebField(in: roots, fetch: fetch)
            }
        }
        let verified = try await PasteEditMenu.resolveWebField(in: visible, fetch: fetch)
        #expect(verified?.frame == CGRect(x: 31, y: 439, width: 162, height: 32))
        #expect(queries.isEmpty)

        let field = try await PasteEditMenu.resolveWebField(in: [menu], fetch: fetch)
        #expect(queries == [nil, AccessibilityPoint(x: 186, y: 452)])
        #expect(field?.frame == CGRect(x: 31, y: 439, width: 162, height: 32))
        #expect(field?.isEmpty == true)
    }

    @Test("Only one focused field of a web page is a web field")
    func focusedWebField() throws {
        let web = try callout()
        #expect(PasteEditMenu.focusedWebField(in: web) == CGRect(x: 31, y: 439, width: 162, height: 32))
        #expect(PasteEditMenu.hasEditingTarget(in: web))
        #expect(PasteEditMenu.focusedWebField(in: web + web) == nil)
        let native = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"TextField","traits":["TextEntry","IsEditing"],"frame":{"x":31,"y":439,"width":162,"height":32}},
         {"type":"TextField","traits":["TextEntry","WebContent"],"frame":{"x":31,"y":500,"width":162,"height":32}}]
        """.utf8))
        #expect(PasteEditMenu.focusedWebField(in: native) == nil)
        #expect(PasteEditMenu.hasEditingTarget(in: native))
    }

    @Test("A modal dismissal point must not hit a menu action")
    func dismissalAvoidsMenuActions() throws {
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data("""
        [{"type":"Application","frame":{"x":0,"y":0,"width":400,"height":800},"children":[
          {"type":"Group","children":[
            {"type":"Button","AXLabel":"Paste","frame":{"x":250,"y":150,"width":80,"height":40}},
            {"type":"Button","AXLabel":"Search Web","AXUniqueId":"dd-search-web","frame":{"x":100,"y":380,"width":200,"height":40}}
          ]},
          {"type":"Button","AXLabel":"Dismiss context menu","frame":{"x":0,"y":0,"width":400,"height":800}}
        ]}]
        """.utf8))
        let target = try #require(PasteEditMenu.dismissalTarget(in: roots))
        #expect(target.frame.midX == 8)
        #expect(target.frame.midY == 400)
        #expect(PasteEditMenu.item(labels: PasteEditMenu.pasteLabels, in: roots, excluding: []) != nil)
        #expect(PasteEditMenu.dismissalTarget(in: [try element("Paste")]) == nil)
    }

    @Test("Replacement captures an app baseline after the existing menu closes")
    @MainActor
    func existingMenuIsDismissed() async throws {
        var dismissed = false
        var instant = ContinuousClock.now
        let menu = [try element("Paste", type: "MenuItem")]
        let app = [try element("Paste", id: "app-paste-button")]
        let roots = try await PasteEditMenu.prepare(
            fetch: { dismissed ? app : menu },
            dismiss: { _ in dismissed = true }, timeout: 1,
            now: { instant }, sleep: { instant = instant.advanced(by: .milliseconds(120)) }
        )
        #expect(dismissed)
        #expect(PasteEditMenu.items(in: roots).first?.identifier == "app-paste-button")
    }

    @Test("A menu that cannot be dismissed is refused before Paste")
    @MainActor
    func persistentMenuIsRefused() async throws {
        let menu = [try element("Paste", type: "MenuItem")]
        var instant = ContinuousClock.now
        await #expect(throws: (any Error).self) {
            try await PasteEditMenu.prepare(
                fetch: { menu }, dismiss: { _ in }, timeout: 0.01,
                now: { instant }, sleep: { instant = instant.advanced(by: .milliseconds(120)) }
            )
        }
    }

    @Test("Replacement without Select All requires positive empty-field evidence")
    func missingSelectAllIsRefused() throws {
        #expect(throws: (any Error).self) {
            try PasteEditMenu.validateReplacement(selectAll: nil, emptyTargetConfirmed: false)
        }
        try PasteEditMenu.validateReplacement(selectAll: nil, emptyTargetConfirmed: true)
        try PasteEditMenu.validateReplacement(
            selectAll: PasteEditMenu.Item(label: "Select All", frame: .zero), emptyTargetConfirmed: false
        )
    }

    @Test("Only an explicit empty value on one editing text control proves emptiness")
    func emptyEditingTarget() throws {
        func field(value: String = "\"\"", type: String = "TextField", traits: String = "[\"TextEntry\",\"IsEditing\"]") throws -> AccessibilityElement {
            try JSONDecoder().decode(AccessibilityElement.self, from: Data("""
            {"type":"\(type)","AXValue":\(value),"traits":\(traits)}
            """.utf8))
        }
        #expect(PasteEditMenu.emptyEditingTargetConfirmed(in: [try field()]))
        #expect(!PasteEditMenu.emptyEditingTargetConfirmed(in: []))
        #expect(!PasteEditMenu.emptyEditingTargetConfirmed(in: [try field(value: "null")]))
        #expect(!PasteEditMenu.emptyEditingTargetConfirmed(in: [try field(value: "\"existing\"")]))
        #expect(!PasteEditMenu.emptyEditingTargetConfirmed(in: [try field(value: "\" \"")]))
        #expect(!PasteEditMenu.emptyEditingTargetConfirmed(in: [try field(type: "SecureTextField")]))
        #expect(!PasteEditMenu.emptyEditingTargetConfirmed(in: [try field(traits: "[\"TextEntry\",\"IsEditing\",\"SecureTextField\"]")]))
        #expect(!PasteEditMenu.emptyEditingTargetConfirmed(in: [try field(traits: "[]")]))
        #expect(!PasteEditMenu.emptyEditingTargetConfirmed(in: [try field(), try field()]))
    }

    @Test("Native Select All translations include Japanese, German, Russian and Portuguese",
          arguments: ["すべてを選択", "Alles", "Выбрать все", "Selecionar Tudo", "Selecionar tudo"])
    func selectAllLocalization(label: String) throws {
        #expect(PasteEditMenu.item(labels: PasteEditMenu.selectAllLabels, in: [try element(label, type: "MenuItem")], excluding: [])?.label == label)
    }

    @Test("Native MenuItem roles identify a menu already on screen")
    func existingMenu() throws {
        #expect(PasteEditMenu.isPresented(in: [try element("Paste", type: "MenuItem")]))
    }
}

@Suite("Paste duration validation")
@MainActor
struct PasteDurationValidationTests {
    @Test("Invalid waits are rejected before any clipboard or HID action", arguments: [-1.0, 0.0, Double.nan, Double.infinity, Double.greatestFiniteMagnitude])
    func invalidWait(value: Double) {
        #expect(throws: (any Error).self) {
            try IOSSimPasteCommand.validateOptions(text: "text", useStdin: false, inputFile: nil, viaMenu: true,
                targetID: "field", targetX: nil, targetY: nil, longPressDuration: value)
        }
        #expect(throws: (any Error).self) {
            try IOSSimPasteCommand.validateOptions(text: "text", useStdin: false, inputFile: nil, viaMenu: false,
                targetID: nil, targetX: nil, targetY: nil, menuTimeout: value)
        }
    }
}

@Suite("Host-wide pasteboard lock")
struct PasteboardLockTests {
    @Test("A second lease waits, times out, and succeeds after release")
    func serialization() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("paste-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var first: PasteboardLock? = try await PasteboardLock.acquire(directory: directory)
        await #expect(throws: (any Error).self) {
            try await PasteboardLock.acquire(directory: directory, timeout: 0.05)
        }
        withExtendedLifetime(first) {}
        first = nil
        let second = try await PasteboardLock.acquire(directory: directory, timeout: 0.05)
        withExtendedLifetime(second) {}
    }

    @Test("A symlink is refused without touching its target")
    func rejectsSymlink() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("paste-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("target")
        try Data("preserve".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("pasteboard.lock"), withDestinationURL: target)
        await #expect(throws: (any Error).self) { try await PasteboardLock.acquire(directory: directory) }
        #expect(try Data(contentsOf: target) == Data("preserve".utf8))
    }
}
