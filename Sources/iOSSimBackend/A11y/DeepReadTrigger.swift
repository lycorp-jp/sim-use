// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Signs in the normal tree that a test client gets more elements.
///
/// The rules come from 43 screens on three devices (docs/ai/023-deep-read).
/// They use structure, roles, traits and frames, and no text, so they do not
/// depend on the language. A wrong sign costs time and changes no result.
/// `DeepReadTriggerTests` has the expected signs of each screen.
enum DeepReadTrigger {
    enum Signal: String, CaseIterable {
        case map
        /// An adjustable button above a grid of seven columns.
        case date
        /// A segmented control without segments.
        case tab
        /// An element with a name, no known role and no children.
        case generic
        /// A search field and a scrollable group without children: a map on iPad has no map trait.
        case fallback
    }

    /// `roots` must be the tree as it was read, before elements from hit-tests are added.
    static func signals(in roots: [[String: Any]]) -> [Signal] {
        var found: Set<Signal> = []
        var hasSearchField = false, hasEmptyScrollGroup = false
        var buttons: [[String: Any]] = []

        func visit(_ node: [String: Any]) {
            let role = node["role"] as? String
            let traits = node["traits"] as? [String] ?? []
            let children = node["children"] as? [[String: Any]] ?? []
            if traits.contains("Map") { found.insert(.map) }
            if traits.contains("SearchField") { hasSearchField = true }
            if role == "AXButton" { buttons.append(node) }
            if children.isEmpty {
                if role == "AXTabGroup" { found.insert(.tab) }
                // A name of U+200B is empty here, and one of U+001C...U+001F is not. The Python
                // script that the rules were validated with has both the other way round.
                if role == "AXGenericElement",
                   let label = node["AXLabel"] as? String,
                   !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { found.insert(.generic) }
                if role == "AXGroup", traits.contains("Scrollable") { hasEmptyScrollGroup = true }
            }
            children.forEach(visit)
        }
        roots.forEach(visit)

        if hasSearchField, hasEmptyScrollGroup { found.insert(.fallback) }
        if hasCalendarGrid(buttons) { found.insert(.date) }
        return Signal.allCases.filter(found.contains)
    }

    /// Two rows of buttons, or more, that each fill the seven columns below an adjustable button.
    private static func hasCalendarGrid(_ buttons: [[String: Any]]) -> Bool {
        let frames = buttons.compactMap(frame)
        return buttons.contains { header in
            guard (header["traits"] as? [String])?.contains("Adjustable") == true,
                  let header = frame(header), header.width > 0 else { return false }
            var rows: [Double: Set<Int>] = [:]
            for button in frames where button.width > 0 && button.height > 0 {
                let x = (button.x + button.width / 2 - header.x) / header.width
                let y = button.y + button.height / 2
                if x >= 0, x < 1, y > header.y + header.height {
                    rows[y.rounded(.toNearestOrEven), default: []].insert(Int(7 * x))
                }
            }
            return rows.values.count { $0.count == 7 } >= 2
        }
    }

    private static func frame(_ node: [String: Any]) -> (x: Double, y: Double, width: Double, height: Double)? {
        guard let frame = node["frame"] as? [String: Any],
              let x = (frame["x"] as? NSNumber)?.doubleValue, let y = (frame["y"] as? NSNumber)?.doubleValue,
              let width = (frame["width"] as? NSNumber)?.doubleValue,
              let height = (frame["height"] as? NSNumber)?.doubleValue else { return nil }
        return (x, y, width, height)
    }
}
