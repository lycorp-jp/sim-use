// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Adds the controls of a web page that the search with hit-tests missed.
///
/// The tree of an app does not have the elements of a web page, because another
/// process owns them. `CollapsedChildrenRecovery` finds them with hit-tests at
/// the points of a grid, and a small control can be between two points. The app
/// also has a flat list of its visible elements, with those of the web page. A
/// control from the list that no element of the tree matches gets a hit-test at
/// its centre. For links an empty centre can still leave part of the link usable.
@MainActor
enum WebControlRecovery {
    /// iOS gives the elements that are visible on the screen. Attribute 2095 has
    /// all elements of the page, but it takes seconds on a long one.
    static let visibleElementsAttribute = 3015

    /// Role codes in the translation framework.
    static let linkRole = 8
    static let staticTextRole = 14

    /// Each element costs a request. The densest page that was measured shows 389, on the largest iPad.
    static let limit = 500

    static let limitAdvisory = CommandAdvisory(
        kind: .webElementLimit,
        message: "This web page shows more than \(limit) elements, and only the first \(limit) were checked. If a control is not in the outline, take a screenshot and tap with coordinates."
    )

    struct Link: Equatable {
        let label: String
        let identifier: String?

        @MainActor static func identity(of node: [String: Any]) -> Link? {
            guard node["role"] as? String == "AXLink", WebControlRecovery.isWebContent(node),
                  let label = node["AXLabel"] as? String, !label.isEmpty else { return nil }
            return Link(label: label, identifier: node["AXUniqueId"] as? String)
        }
    }

    struct Element {
        /// The process that owns the element.
        let pid: Int
        let frame: CGRect
        let isText: Bool
        var link: Link?
    }

    struct Listing {
        var elements: [Element] = []
        var isComplete = true
    }

    /// Shared by the links in one visible list.
    final class Search {
        private var remaining = 16
        var interiors: [WebLinkInterior] = []
        private var incomplete = false

        @MainActor
        func find(
            _ link: Link, in frame: CGRect, display: CGRect, probe: CollapsedChildrenRecovery.PointProbe
        ) async throws -> (node: [String: Any], point: CGPoint)? {
            for point in WebLinkInterior.candidates(in: frame, display: display) {
                guard remaining > 0 else { incomplete = true; break }
                remaining -= 1
                guard let node = try await WebLinkInterior.hit(point, using: probe) else { continue }
                // Another control can cover the link. Do not search past it.
                guard Link.identity(of: node) == link else { break }
                return (node, point)
            }
            return nil
        }

        var advisory: CommandAdvisory? {
            guard incomplete else { return nil }
            return CommandAdvisory(kind: .webElementLimit, message: "Some web links may be missing because the limit for checking alternate points was reached.")
        }
    }

    struct Result {
        let roots: [[String: Any]]
        var advisory: CommandAdvisory?
        var listed = 0
        var added = 0
        var uncorrectedWeb: Set<Int> = []
        var search = Search()
    }

    /// Adds the missed controls to `roots`. A list that cannot be read leaves `roots` as they are.
    /// When the service does not answer, `AccessibilityRead` keeps that, and the read of the screen fails.
    static func complete(
        _ roots: [[String: Any]],
        display: CGRect,
        logger: SimUseLogger,
        list: () async throws -> Listing,
        unplaced: Set<Int> = [],
        transform: WebLinkPlacement.Transform? = nil,
        probe: CollapsedChildrenRecovery.PointProbe
    ) async throws -> Result {
        guard hasWebContent(roots) else { return Result(roots: roots) }
        do {
            try Task.checkCancellation()
            let listing = try await list()
            var risks: Set<Int> = []
            let search = Search()
            let added = try await missing(
                from: roots, elements: listing.elements, display: display, transform: transform, search: search, probe: probe
            ).filter { node in
                guard let pid = (node["pid"] as? NSNumber)?.intValue, unplaced.contains(pid) else { return true }
                guard isWebContent(node) else { return false }
                risks.insert(pid)
                return true
            }
            // The list can contain the first scaled link. Do not classify
            // rounding errors from a verified transform as fresh drift.
            let completed = append(added, to: roots)
            if !added.isEmpty { risks.formUnion(WebLinkPlacement.risks(in: completed)) }
            if let transform { risks.remove(transform.pid) }
            let advisory = listing.isComplete ? nil : limitAdvisory
            return Result(
                roots: completed, advisory: risks.isEmpty ? advisory : WebLinkPlacement.warning,
                listed: listing.elements.count, added: added.count, uncorrectedWeb: risks, search: search)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.info().log("Could not list the web elements, keeping the tree without them: \(error.localizedDescription)")
            return Result(roots: roots)
        }
    }

    /// Reads the first `limit` of `items`. `read` sends a request, and gives nil when it does not have all values.
    static func listing<Item>(of items: [Item], read: (Item) throws -> Element?) throws -> Listing {
        let elements = try items.prefix(limit).compactMap { item in
            try Task.checkCancellation()
            return try read(item)
        }
        return Listing(elements: elements, isComplete: items.count <= limit)
    }

    /// Whether the search found an element of a web page. Without one there is nothing to complete.
    static func hasWebContent(_ nodes: [[String: Any]]) -> Bool {
        nodes.contains { node in
            isWebContent(node) || hasWebContent(node["children"] as? [[String: Any]] ?? [])
        }
    }

    static func isWebContent(_ node: [String: Any]) -> Bool {
        (node["traits"] as? [String])?.contains("WebContent") == true
    }

    /// The controls among `elements` that `roots` does not have. Texts stay out: a page has one
    /// for each part of a sentence, such as a comma between two links.
    static func missing(
        from roots: [[String: Any]],
        elements: [Element],
        display: CGRect,
        transform: WebLinkPlacement.Transform? = nil,
        search: Search = Search(),
        probe: CollapsedChildrenRecovery.PointProbe
    ) async throws -> [[String: Any]] {
        var known: [CGRect] = []
        func collect(_ nodes: [[String: Any]]) {
            for node in nodes {
                if let frame = CollapsedChildrenRecovery.rect(of: node) { known.append(frame) }
                collect(node["children"] as? [[String: Any]] ?? [])
            }
        }
        collect(roots)

        var added: [[String: Any]] = []
        for element in elements where !element.isText {
            let placement = transform?.pid == element.pid ? transform : nil
            let frame = placement?.corrected(element.frame) ?? element.frame
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            guard !frame.isEmpty, display.contains(centre), !known.contains(where: { isSame($0, frame) }) else { continue }
            let raw: [String: Any]
            var interior: CGPoint?
            do {
                if let node = try await WebLinkInterior.hit(centre, using: probe) {
                    raw = node
                } else {
                    guard let link = element.link,
                          let hit = try await search.find(link, in: frame, display: display, probe: probe) else { continue }
                    raw = hit.node
                    interior = hit.point
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch { continue }
            // Another element at the centre covers this one, and a tap would go to it. The page can
            // also have changed after the list was read.
            var hit = placement?.apply(raw) ?? raw
            guard let found = CollapsedChildrenRecovery.rect(of: hit), isSame(found, frame),
                  (hit["pid"] as? NSNumber)?.intValue == element.pid,
                  let role = hit["role"] as? String, role != "AXStaticText" else { continue }
            if let point = interior {
                guard found.contains(point), let rawFrame = CollapsedChildrenRecovery.rect(of: raw) else { continue }
                search.interiors.append(WebLinkInterior(pid: element.pid, frame: found, rawFrame: rawFrame, point: point))
            }
            hit["synthesized"] = true
            hit["children"] = [[String: Any]]()
            added.append(hit)
            known.append(found)
        }
        try Task.checkCancellation()
        return added
    }

    static func append(_ added: [[String: Any]], to roots: [[String: Any]]) -> [[String: Any]] {
        guard !added.isEmpty, var app = roots.first else { return roots }
        app["children"] = (app["children"] as? [[String: Any]] ?? []) + added
        return [app] + roots.dropFirst()
    }

    private static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1.5 && abs(a.minY - b.minY) < 1.5
            && abs(a.width - b.width) < 1.5 && abs(a.height - b.height) < 1.5
    }
}
