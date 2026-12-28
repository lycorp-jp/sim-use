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

    /// The most requests of this step in one read, for all pages together. The
    /// complete read of the added elements comes after it.
    static let limit = 400
    /// The search in reading order stops when so many elements in sequence are
    /// above or below the view. So a long page costs no more than a short one.
    static let reach = 12

    /// The numbers of the attributes on the device.
    enum Attribute {
        /// All elements below an element, in reading order.
        static let allElements = 2095
        /// For an element of a web page: the element of the app that shows the page.
        static let container = 2011
        /// The scroll views and the bars of an app that is not behind a panel.
        static let containers = 5061
    }

    private struct View {
        let container: AXPTranslationObject
        /// The place of the view on the screen.
        let frame: CGRect

        /// The wrong rectangle is not at the place of the view.
        var isMoved: Bool { abs(frame.minX) > 1 || abs(frame.minY) > 1 }
    }

    private struct Page {
        let view: View
        let elements: [AXPTranslationObject]
        var frame: CGRect { view.frame }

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
    /// appends the elements that the device did not list. The first node is the app.
    mutating func correct(_ nodes: inout [Node], seen: inout Set<ElementID>) async throws -> DeviceReadReport.WebPage {
        let parents = Set(nodes.map(\.parent))
        var open = nodes.indices.dropFirst().filter { nodes[$0].isWeb && !parents.contains($0) }
        var places: [CGRect] = []
        var isAtCorner = false
        while let first = open.first, let last = open.last, let view = try await view(of: nodes[first].element) {
            places.append(view.frame)
            // The list of a page at the corner is right. A request for all its elements
            // waits for the device's own copy of the page, and the service can crash
            // while it makes that copy.
            if !view.isMoved, try await container(of: nodes[last].element).map(ElementID.init) == ElementID(view.container) {
                isAtCorner = true
                break
            }
            try await correct(&nodes, open: &open, of: page(in: view), seen: &seen)
            guard open.first != first else { break }
        }
        for page in try await otherPages(in: nodes[0].element, except: places) {
            try await correct(&nodes, open: &open, of: page, seen: &seen)
        }
        // The place of these elements could not be checked. But when the first one and
        // the last one are in a page at the corner, those between them are too: the
        // elements of a page come in sequence.
        if !open.isEmpty, !isAtCorner { report.isComplete = false }
        return report
    }

    /// `open` has the listed elements whose page was not found yet.
    private mutating func correct(_ nodes: inout [Node], open: inout [Int], of page: Page, seen: inout Set<ElementID>) async throws {
        let ids = Set(page.elements.map(ElementID.init))
        let listed = open.filter { ids.contains(ElementID(nodes[$0].element)) }
        open.removeAll(where: Set(listed).contains)
        guard page.view.isMoved, !page.elements.isEmpty else { return }
        var known = Dictionary(listed.map { (ElementID(nodes[$0].element), nodes[$0].frame) }, uniquingKeysWith: { first, _ in first })
        for index in listed where !page.shows(nodes[index].frame) {
            nodes[index].result = nil
            report.removed += 1
        }
        let parent = listed.first.map { nodes[$0].parent } ?? 0
        for index in try await visible(in: page, known: &known) where seen.insert(ElementID(page.elements[index])).inserted {
            nodes.append(Node(element: page.elements[index], parent: parent))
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
            for (index, frame) in zip(unknown, try await frames(of: unknown.map { page.elements[$0] })) { known[ids[index]] = frame }
        }
        return indexes(where: page.shows)
    }

    /// In most pages the elements that come later are lower.
    private mutating func firstBelowTop(of page: Page, known: inout [ElementID: CGRect]) async throws -> Int {
        var (low, high) = (0, page.elements.count - 1)
        while low < high {
            let middle = (low + high) / 2
            let frame = try await frames(of: [page.elements[middle]])[0]
            known[ElementID(page.elements[middle])] = frame
            if frame.maxY > page.frame.minY { high = middle } else { low = middle + 1 }
        }
        return low
    }

    private mutating func container(of element: AXPTranslationObject) async throws -> AXPTranslationObject? {
        try await attribute(Attribute.container, of: element) as? AXPTranslationObject
    }

    /// The web view that shows `element`.
    private mutating func view(of element: AXPTranslationObject) async throws -> View? {
        guard let container = try await container(of: element) else { return nil }
        let frame = try await frames(of: [container])[0]
        return frame.isEmpty ? nil : View(container: container, frame: frame)
    }

    private mutating func page(in view: View) async throws -> Page {
        Page(view: view, elements: try await attribute(Attribute.allElements, of: view.container) as? [AXPTranslationObject] ?? [])
    }

    /// A page without any element in the wrong rectangle is not in the list at all.
    private mutating func otherPages(in app: AXPTranslationObject, except places: [CGRect]) async throws -> [Page] {
        let containers = try await attribute(Attribute.containers, of: app) as? [AXPTranslationObject] ?? []
        var pages: [Page] = []
        for (container, frame) in zip(containers, try await frames(of: containers)) where !frame.isEmpty && !places.contains(frame) {
            let view = View(container: container, frame: frame)
            // The list of a view at the corner is right.
            guard view.isMoved else { continue }
            let page = try await page(in: view)
            // Another process owns the elements of a web page.
            if try await isWebPage(page.elements.filter { $0.pid != app.pid }) { pages.append(page) }
        }
        return pages
    }

    // MARK: Requests

    /// Counts the requests. Without this number, the page can have more elements.
    private mutating func take(_ count: Int) -> Int {
        let allowed = min(count, Self.limit - requests)
        if allowed < count { report.isComplete = false }
        requests += allowed
        return allowed
    }

    private mutating func attribute(_ number: Int, of element: AXPTranslationObject) async throws -> Any? {
        take(1) == 1 ? try await session.guestAttribute(number, of: element) : nil
    }

    /// The first element that answers decides.
    private mutating func isWebPage(_ elements: [AXPTranslationObject]) async throws -> Bool {
        for element in elements {
            guard take(1) == 1 else { return false }
            try session.requestValues([.traits], of: element)
            if let values = try await session.nextValues() { return ElementValues.isWebContent(values) }
            report.isComplete = false
        }
        return false
    }

    /// Zero for an element that does not answer, or is after the limit.
    private mutating func frames(of elements: [AXPTranslationObject]) async throws -> [CGRect] {
        let allowed = take(elements.count)
        var frames: [CGRect] = []
        var sent = 0
        while frames.count < allowed {
            while sent < allowed, sent - frames.count < FrameTreeReader.window {
                try session.requestValues([.frame], of: elements[sent])
                sent += 1
            }
            let values = try await session.nextValues()
            if values == nil { report.isComplete = false }
            frames.append(values.map(ElementValues.frame) ?? .zero)
        }
        return frames + Array(repeating: .zero, count: elements.count - allowed)
    }
}
