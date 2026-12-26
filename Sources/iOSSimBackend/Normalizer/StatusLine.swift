// SPDX-License-Identifier: Apache-2.0
import SimUseCore

/// A text-only projection. The clock can sort into a side region while
/// signal and battery sort into Top, with app controls between them.
struct StatusLine {
    let anchor: Int
    let hidden: Set<Int>
    let line: String

    init?(entries: [Outline.Entry], screen: Outline.Frame, element: (Int) -> AccessibilityElement) {
        var items: [Outline.Entry] = []
        var emptyIsland: Int?
        for (index, entry) in entries.enumerated() {
            let node = element(index)
            guard let traits = node.traits, traits.contains("StatusBarElement"),
                  entry.role == "GenericElement" || entry.role == "StaticText",
                  entry.uniqueId != "breadcrumb", entry.aliases.list == nil,
                  entry.states.isEmpty, !entry.label.isEmpty, entry.touch == nil,
                  node.children?.isEmpty != false, traits.allSatisfy(Self.passive.contains)
            else { continue }

            if traits.contains("AllowsLayoutChangeInStatusBar") {
                items.append(entry)
            } else if entry.role == "GenericElement",
                      entry.label == "Dynamic Island, Empty" || entry.label == "灵动岛，空" {
                emptyIsland = entry.aliases.at
            }
        }

        // Require a horizontal strip near the top with a small icon on
        // the right. A vertical column on a secondary display is ambiguous.
        items.sort { $0.frame.x < $1.frame.x }
        guard items.count >= 2, let icon = items.last, icon.role == "GenericElement" else { return nil }
        let frame = icon.frame
        let y = frame.y + frame.height / 2
        guard frame.x >= screen.width / 2, frame.x + frame.width <= screen.width,
              frame.y >= 0, frame.y + frame.height <= screen.height,
              frame.width > 0, frame.width <= 3 * frame.height, y < OutlineFormatter.yBandInset,
              items.allSatisfy({ $0.frame.y <= y && y < $0.frame.y + $0.frame.height })
        else { return nil }

        anchor = icon.aliases.at
        var omitted = Set(items.dropLast().map { $0.aliases.at })
        if let emptyIsland { omitted.insert(emptyIsland) }
        hidden = omitted
        let label = items.map { OutlineFormatter.escapeAndTruncate($0.label, maxGraphemes: 60) }
            .joined(separator: " · ")
        line = "  @\(anchor)  StatusBar  \"\(label)\"  (\(frame.x),\(frame.y) \(frame.width)x\(frame.height))"
    }

    private static let passive: Set<String> = [
        "StatusBarElement", "AllowsLayoutChangeInStatusBar", "StaticText", "Scrollable", "UpdatesFrequently",
    ]
}
