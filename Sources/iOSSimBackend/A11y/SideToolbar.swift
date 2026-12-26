// SPDX-License-Identifier: Apache-2.0
import SimUseCore

/// The native controls of an embedded Safari page. The toolbar can be on either
/// side, and the root can still have portrait bounds in landscape (docs/ai/063).
struct SideToolbar {
    private let app: Int
    private let service: Int
    private let address: String
    private let height: Double
    private let column: Int

    // Match the whole-point centres that OutlineCache stores for a numbered tap.
    private static func centre(_ frame: AccessibilityElement.Frame) -> Int {
        Int(frame.x.rounded()) + Int(frame.width.rounded()) / 2
    }

    init?(in roots: [AccessibilityElement]) {
        guard let root = roots.first, root.type == "Application", let app = root.pid else { return nil }
        let elements = root.flattened()
        func native(_ id: String, _ type: String) -> AccessibilityElement? {
            elements.first { $0.AXUniqueId == id && $0.type == type && $0.traits?.contains("WebContent") != true }
        }
        guard let share = native("ShareButton", "Button"), let service = share.pid, service != app,
              let first = share.frame, let open = native("OpenInSafariButton", "Button"), open.pid == service,
              let last = open.frame, first.y + first.height <= last.y, Self.centre(first) == Self.centre(last) else { return nil }

        // After a reboot the service sometimes omits the URL identifier.
        // Require a single updating address above the buttons in that same process.
        let labels = elements.filter {
            $0.type == "GenericElement" && $0.pid == service && $0.traits?.contains("WebContent") != true
                && ($0.AXUniqueId == "URL" || ($0.AXUniqueId == nil && $0.traits?.contains("UpdatesFrequently") == true))
                && $0.AXValue?.isEmpty == false && ($0.frame?.y ?? .infinity) < first.y
        }
        guard labels.count == 1, let url = labels.first, let address = url.AXValue,
              let label = url.frame, label.height > 0 else { return nil }
        self.app = app
        self.service = service
        self.address = address
        self.height = label.height
        self.column = Self.centre(first)
    }

    func expanded(in roots: [AccessibilityElement]) -> Bool {
        // The small text was 14 pt and the full text 20 pt. Allow for rounding
        // and text size changes rather than matching a specific font size.
        guard let after = SideToolbar(in: roots) else { return false }
        return after.app == app && after.service == service && after.address == address
            && after.column == column && after.height > height * 1.25
    }

    /// A hint that a point probe alone cannot establish the state of the bar.
    static func possible(in cached: OutlineCache.Payload) -> Bool {
        guard let share = cached.entries.first(where: { $0.uniqueId == "ShareButton" }),
              let open = cached.entries.first(where: { $0.uniqueId == "OpenInSafariButton" }) else { return false }
        return share.x == open.x && share.y < open.y
    }
}
