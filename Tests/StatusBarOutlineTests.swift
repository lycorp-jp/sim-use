// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
import Foundation
@testable import iOSSimBackend
import SimUseCore
import Testing

struct StatusBarOutlineTests {
    private typealias Node = [String: Any]

    private func item(_ label: String, _ x: Int, _ width: Int, type: String = "GenericElement",
                      id: String? = nil, traits: [String] = ["AllowsLayoutChangeInStatusBar"]) -> Node {
        var node: Node = ["AXLabel": label, "type": type, "traits": ["StatusBarElement"] + traits,
                          "frame": ["x": x, "y": 20, "width": width, "height": 20]]
        node["AXUniqueId"] = id
        return node
    }

    private var items: [Node] {
        [
            item("11:29 PM", 53, 42, type: "StaticText"),
            item("Dynamic Island, Empty", 138, 125, traits: []),
            item("Cellular", 288, 19),
            item("SSID, 3 of 3 Wi-Fi bars", 315, 17, id: "3 of 3 Wi-Fi bars"),
            item("100% battery power", 339, 27),
        ]
    }

    private func render(_ children: [Node], compact: Bool = true) throws -> Outline {
        let root: Node = ["type": "Application", "AXLabel": "Settings", "children": children,
                          "frame": ["x": 0, "y": 0, "width": 402, "height": 874]]
        let data = try JSONSerialization.data(withJSONObject: [root])
        let tree = try JSONDecoder().decode([AccessibilityElement].self, from: data)
        return OutlineFormatter.render(tree: tree, compactStatusBar: compact)
    }

    @Test func onlyFullTextReadsUseTheSummary() throws {
        let device = ["--device", "9CD7C6E7-45B3-4E59-BBF2-4D12A9457CD0"]
        for args in [[], ["--json"], ["--json", "--no-raw"], ["--point", "350,32"]] {
            let top = try DescribeUI.parse(device + args).makeIOSSubcommand()
            let ios = try IOSSimDescribeUICommand.parse(device + args)
            #expect(top.compactStatusBar == args.isEmpty)
            #expect(ios.compactStatusBar == args.isEmpty)
        }
    }

    @Test func keepsTheOriginalTargets() throws {
        let full = try render(items, compact: false)
        let compact = try render(items)
        #expect(compact.entries == full.entries)
        #expect(compact.sourceIndices == full.sourceIndices)
        #expect(full.text.contains("Dynamic Island, Empty"))
        #expect(compact.text == """
        App: Settings  402x874

        [Top  y<120]
          @5  StatusBar  "11:29 PM · Cellular · SSID, 3 of 3 Wi-Fi bars · 100% battery power"  (339,20 27x20)

        """)
        #expect(compact.text.utf8.count <= 142)
    }

    @Test func preservesInteractiveAndUnknownItems() throws {
        var nodes = items
        nodes[1]["AXLabel"] = "Live Activity"
        nodes += [
            item("Return to Safari", 12, 38, type: "Button", id: "breadcrumb"),
            item("Call", 98, 30, traits: ["AllowsLayoutChangeInStatusBar", "Button"]),
        ]
        let output = try render(nodes).text
        #expect(output.contains("StatusBar"))
        #expect(output.contains("Button  \"Return to Safari\"  #breadcrumb"))
        #expect(output.contains("GenericElement  \"Live Activity\""))
        #expect(output.contains("GenericElement  \"Call\""))
    }

    @Test func clockInAnotherRegionDoesNotHideInterveningButtons() throws {
        let bar = try render(items)
        let clock = bar.entries[0]
        let displaced = Outline.Entry(
            aliases: .init(at: 37), role: clock.role, label: clock.label,
            frame: clock.frame, region: .init(kind: "Leading", label: nil), states: []
        )
        let button = Outline.Entry(
            aliases: .init(at: 6), role: "Button", label: "Icon", frame: clock.frame,
            region: clock.region, states: []
        )
        let entries = Array(bar.entries.dropFirst()) + [button, displaced]
        let nodes = Array(items.dropFirst()) + [item("Icon", 20, 10, type: "Button"), items[0]]
        let tree = try JSONDecoder().decode([AccessibilityElement].self, from: JSONSerialization.data(withJSONObject: nodes))
        let line = try #require(StatusLine(entries: entries, screen: bar.screen, element: { tree[$0] }))
        #expect(line.hidden == [2, 3, 4, 37])
        #expect(line.anchor == 5)
        #expect(line.line.contains("11:29 PM · Cellular"))
    }

    @Test func needsAHorizontalRowAndASafeTarget() throws {
        var vertical = items
        vertical[0]["frame"] = ["x": 53, "y": 200, "width": 42, "height": 20]
        var plain = items
        for i in plain.indices { plain[i]["traits"] = ["Scrollable"] }
        var clipped = items
        clipped[4]["frame"] = ["x": 398, "y": 20, "width": 27, "height": 20]
        for nodes in [Array(items.prefix(2)), vertical, plain, clipped] {
            #expect(try render(nodes).text == render(nodes, compact: false).text)
        }
    }
}
