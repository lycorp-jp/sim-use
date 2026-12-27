// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import Foundation
import IOSAccessibility
import SimUseCore

/// Corrects the list of the elements of a web page.
///
/// iOS lists the elements that are at least in part inside the web view. But
/// often, and always after its first answer, it uses a rectangle that has the
/// size of the web view and starts at the corner of the screen. The list then has
/// elements that are above the web view or to its left, and not those near its
/// bottom and its right edge. The frames are right. So this step gets the place of
/// the web view and all elements of the page, and applies the rule again.
/// Work record: docs/ai/070-device-ui-with-frames/001-web-pages.md
struct WebPageCorrection {
    typealias Node = FrameTreeReader.Node
    typealias ElementID = FrameTreeReader.ElementID

    /// The most elements with a request for their frame in one read.
    static let limit = 400
    /// The search in reading order stops when so many elements in sequence are
    /// above or below the view. So a long page costs no more than a short one.
    static let reach = 12
    /// The most web views in one read.
    static let maxPages = 4

    /// The numbers of the attributes on the device.
    enum Attribute {
        /// All elements below an element, in reading order.
        static let allElements = 2095
        /// For an element of a web page: the element of the app that shows the page.
        static let container = 2011
        /// The scroll views and the bars of an app that is not behind a panel.
        static let containers = 5061
    }

    private struct Page {
        /// The place of the web view on the screen.
        let frame: CGRect
        let elements: [AXPTranslationObject]

        /// The wrong rectangle is not at the place of the web view.
        var isMoved: Bool { abs(frame.minX) > 1 || abs(frame.minY) > 1 }

        /// iOS does not list an element with 2 points or less inside the view.
        func shows(_ element: CGRect) -> Bool { !element.isEmpty && frame.insetBy(dx: 2, dy: 2).intersects(element) }

        /// Also true for an element beside the view, such as a hidden part of a
        /// horizontal scroll view. More visible elements can follow it.
        func isLevel(with element: CGRect) -> Bool { !element.isEmpty && element.maxY > frame.minY && element.minY < frame.maxY }
    }

    let session: TranslatorSession
    private var report = DeviceReadReport.WebPage()
    private var requests = 0

    init(session: TranslatorSession) { self.session = session }

    /// Removes the result of each listed element that is not on the screen, and
    /// appends the elements that the device did not list. The first node is the
    /// app. Nil when the list was right.
    mutating func correct(_ nodes: inout [Node], seen: inout Set<ElementID>) async throws -> DeviceReadReport.WebPage? {
        let parents = Set(nodes.map(\.parent))
        let leaves = nodes.indices.filter { !parents.contains($0) }
        var open = leaves.filter { nodes[$0].isWeb }
        if open.isEmpty, let page = try await unlistedPage(in: nodes[0].element, listed: leaves.map { nodes[$0].frame }) {
            try await correct(&nodes, listed: [], of: page, seen: &seen)
        }
        for _ in 0..<Self.maxPages {
            guard let first = open.first, let page = try await page(with: nodes[first].element) else { break }
            let ids = Set(page.elements.map(ElementID.init))
            let listed = open.filter { ids.contains(ElementID(nodes[$0].element)) }
            guard !listed.isEmpty else { break }
            open.removeAll(where: Set(listed).contains)
            if page.isMoved { try await correct(&nodes, listed: listed, of: page, seen: &seen) }
        }
        // The place of these elements could not be checked.
        if !open.isEmpty { report.isComplete = false }
        return report == .init() ? nil : report
    }

    private mutating func correct(_ nodes: inout [Node], listed: [Int], of page: Page, seen: inout Set<ElementID>) async throws {
        var known = Dictionary(listed.map { (ElementID(nodes[$0].element), nodes[$0].frame) }, uniquingKeysWith: { first, _ in first })
        for index in listed where !page.shows(nodes[index].frame) {
            nodes[index].result = nil
            report.removed += 1
        }
        let parent = listed.first.map { nodes[$0].parent } ?? 0
        for index in try await visible(in: page, known: &known) where seen.insert(ElementID(page.elements[index])).inserted {
            nodes.append(Node(element: page.elements[index], parent: parent))
            report.added += 1
        }
    }

    /// The indexes of the elements on the screen. `known` has the frames that were read.
    private mutating func visible(in page: Page, known: inout [ElementID: CGRect]) async throws -> [Int] {
        let ids = page.elements.map(ElementID.init)
        func indexes(where matches: (CGRect) -> Bool) -> [Int] { ids.indices.filter { known[ids[$0]].map(matches) == true } }
        // A page can have a fixed bar at the start or at the end.
        var starts = [0, ids.count - 1]
        if indexes(where: page.isLevel).isEmpty { starts.append(try await firstBelowTop(of: page, known: &known)) }
        while true {
            let near = Set((starts + indexes(where: page.isLevel)).flatMap { max($0 - Self.reach, 0)...min($0 + Self.reach, ids.count - 1) })
            let unknown = near.filter { known[ids[$0]] == nil }.sorted()
            guard !unknown.isEmpty else { break }
            guard requests < Self.limit else {
                report.isComplete = false
                break
            }
            let checked = unknown.prefix(Self.limit - requests)
            for (index, frame) in zip(checked, try await frames(of: checked.map { page.elements[$0] })) {
                if frame == nil { report.isComplete = false }
                known[ids[index]] = frame ?? .zero
            }
            requests += checked.count
        }
        return indexes(where: page.shows)
    }

    /// In most pages the elements that come later are lower.
    private mutating func firstBelowTop(of page: Page, known: inout [ElementID: CGRect]) async throws -> Int {
        var (low, high) = (0, page.elements.count - 1)
        while low < high {
            let middle = (low + high) / 2
            let frame = try await frames(of: [page.elements[middle]])[0] ?? .zero
            known[ElementID(page.elements[middle])] = frame
            requests += 1
            if frame.maxY > page.frame.minY { high = middle } else { low = middle + 1 }
        }
        return low
    }

    private func page(with element: AXPTranslationObject) async throws -> Page? {
        guard let container = try await session.guestAttribute(Attribute.container, of: element) as? AXPTranslationObject,
              let frame = try await frames(of: [container])[0], !frame.isEmpty else { return nil }
        return Page(frame: frame, elements: try await allElements(of: container))
    }

    /// A page without any element in the wrong rectangle is not in the list at all.
    private func unlistedPage(in app: AXPTranslationObject, listed: [CGRect]) async throws -> Page? {
        let containers = try await session.guestAttribute(Attribute.containers, of: app) as? [AXPTranslationObject] ?? []
        for (container, frame) in zip(containers, try await frames(of: containers)) {
            guard let frame, !frame.isEmpty else { continue }
            let page = Page(frame: frame, elements: [])
            guard page.isMoved, !listed.contains(where: page.shows) else { continue }
            let elements = try await allElements(of: container)
            // Another process owns the elements of a web page.
            guard let first = elements.first(where: { $0.pid != app.pid }) else { continue }
            try session.requestValues([.traits], of: first)
            if let values = try await session.nextValues(), ElementValues.isWebContent(values) { return Page(frame: frame, elements: elements) }
        }
        return nil
    }

    private func allElements(of element: AXPTranslationObject) async throws -> [AXPTranslationObject] {
        try await session.guestAttribute(Attribute.allElements, of: element) as? [AXPTranslationObject] ?? []
    }

    /// Nil for an element without an answer.
    private func frames(of elements: [AXPTranslationObject]) async throws -> [CGRect?] {
        var frames: [CGRect?] = []
        var sent = 0
        while frames.count < elements.count {
            while sent < elements.count, sent - frames.count < FrameTreeReader.window {
                try session.requestValues([.frame], of: elements[sent])
                sent += 1
            }
            frames.append(try await session.nextValues().map(ElementValues.frame))
        }
        return frames
    }
}
