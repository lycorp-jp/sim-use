// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

@MainActor
@Suite("Web links with an unreachable centre")
struct WebLinkInteriorTests {
    private let display = CGRect(x: 0, y: 0, width: 402, height: 874)
    private let frame = CGRect(x: 7, y: 731, width: 23, height: 11)

    private func link(_ f: CGRect, label: String = "About") -> [String: Any] {
        ["type": "Link", "role": "AXLink", "pid": 2, "traits": ["WebContent"], "AXLabel": label,
         "frame": ["x": f.minX, "y": f.minY, "width": f.width, "height": f.height]]
    }

    private func target(_ rect: CGRect) throws -> AccessibilityElement {
        try JSONDecoder().decode(AccessibilityElement.self, from: JSONSerialization.data(withJSONObject: link(rect)))
    }

    @Test("A listed link with a missing centre can use an interval inside its own row")
    func alreadyListed() async throws {
        var reads = 0
        let check = WebTargetCheck(pids: [2], display: display) { p in
            reads += 1
            guard p.x >= 24 else { throw SimulatorReadError.noTranslationObject }
            // A second link with the same name starts before the bottom of the reported box.
            return link(p.y < 739 ? frame : frame.offsetBy(dx: 0, dy: 12))
        }
        let point = try #require(try await check.point(for: target(frame)))
        #expect(point.x >= 24)
        #expect(point.y + 2.5 < 739)
        #expect(reads <= 5)
    }

    private func visible(_ rect: CGRect) -> WebControlRecovery.Element {
        .init(pid: 2, frame: rect, isText: false, link: .init(label: "About", identifier: nil))
    }

    @Test("An empty centre permits a point away from any display edge")
    func directions() async throws {
        for (rect, expected) in [
            (CGRect(x: 2, y: 80, width: 24, height: 24), CGPoint(x: 23, y: 92)),
            (CGRect(x: 376, y: 80, width: 24, height: 24), CGPoint(x: 379, y: 92)),
            (CGRect(x: 80, y: 2, width: 24, height: 24), CGPoint(x: 92, y: 23)),
            (CGRect(x: 80, y: 848, width: 24, height: 24), CGPoint(x: 92, y: 851)),
        ] {
            var reads: [CGPoint] = []
            let result = try await WebControlRecovery.complete(
                [link(display)], display: display, logger: SimUseLogger(), list: { .init(elements: [visible(rect)]) }
            ) { p in
                reads.append(p)
                if reads.count == 1 { throw SimulatorReadError.noTranslationObject }
                return link(rect)
            }
            #expect(result.added == 1)
            #expect(reads == [CGPoint(x: rect.midX, y: rect.midY), expected])
            let saved = try #require(result.search.interiors.first)
            #expect(saved.point == expected && saved.frame == rect)
            var live: [CGPoint] = []
            let check = WebTargetCheck(pids: [], display: display, interiors: [saved]) { p in
                live.append(p)
                return rect.contains(p) ? link(rect) : nil
            }
            let sent = try #require(try await check.point(for: target(rect)))
            #expect(live.first == expected)
            #expect(live.count <= 4 && live.contains(sent))
            #expect(live.contains { $0.y <= sent.y - 2.5 })
            #expect(live.contains { $0.y >= sent.y + 2.5 })
        }
    }

    @Test("Coverage, errors and non-links do not trigger alternate probes")
    func centreOnly() async throws {
        for mode in ["hit", "covered", "error", "non-link", "native-link"] {
            var reads = 0
            var element = visible(frame)
            if mode == "non-link" { element.link = nil }
            if mode == "native-link" {
                var native = link(frame)
                native["traits"] = ["Link"]
                element.link = WebControlRecovery.Link.identity(of: native)
            }
            let added = try await WebControlRecovery.missing(from: [], elements: [element], display: display) { _ in
                reads += 1
                switch mode {
                case "hit": return link(frame)
                case "covered": return link(display)
                case "error": throw URLError(.timedOut)
                default: return nil
                }
            }
            #expect(reads == 1)
            #expect(added.count == (mode == "hit" ? 1 : 0))
        }
    }

    @Test("A different control stops the search and cancellation escapes")
    func identity() async throws {
        for (key, value) in [("pid", 3 as Any), ("role", "AXButton"), ("AXLabel", "Other"),
                             ("AXUniqueId", "Other"), ("traits", [String]())] {
            var reads = 0
            let added = try await WebControlRecovery.missing(from: [], elements: [visible(frame)], display: display) { _ in
                reads += 1
                if reads == 1 { return nil }
                var node = link(frame)
                node[key] = value
                return node
            }
            #expect(reads == 2 && added.isEmpty)
        }
        await #expect(throws: CancellationError.self) {
            try await WebControlRecovery.missing(from: [], elements: [visible(frame)], display: display) { point in
                if point.x == frame.midX { return nil }
                throw CancellationError()
            }
        }
    }

    @Test("Only an unfinished search reports the shared limit, and centre hits still work")
    func limit() async throws {
        for count in [16, 17] {
            let rects = (0...count).map { frame.offsetBy(dx: 0, dy: -20 * CGFloat($0)) }
            var reads = 0
            let result = try await WebControlRecovery.complete(
                [link(display)], display: display, logger: SimUseLogger(), list: { .init(elements: rects.map(visible)) }
            ) { point in
                reads += 1
                guard let rect = rects.first(where: { $0.contains(point) }) else { return nil }
                return point.x == rect.midX && rect != rects.last ? nil : link(rect)
            }
            #expect(reads == count + 1 + 16)
            #expect(result.added == 17)
            #expect(result.search.interiors.count == 16)
            #expect((result.search.advisory != nil) == (count == 17))
        }
    }

    @Test("A cached batch checks the saved point again and refuses a same-name neighbour")
    func staleBatch() async throws {
        var screen = AccessibilityPoller.ScreenRead(roots: [try target(frame)], calibration: nil)
        let saved = WebLinkInterior(pid: 2, frame: frame, rawFrame: frame, point: CGPoint(x: 27, y: frame.midY))
        var current = frame
        var probes: [CGPoint] = []
        screen.webCheck = WebTargetCheck(pids: [], display: display, interiors: [saved]) { point in
            probes.append(point)
            return link(current)
        }
        func resolve() async throws -> AccessibilityPoller.ResolvedHIDTarget {
            try await AccessibilityPoller.resolveWithPollingHIDTarget(
                query: .label("About"), simulatorUDID: "test", waitTimeout: 0, pollInterval: 0,
                screenProvider: { _ in screen }, touch: .activation, logger: SimUseLogger())
        }
        let verified = try await resolve()
        #expect(verified.ui.x == Double(saved.point.x))
        current = frame.offsetBy(dx: 0, dy: 12)
        probes = []
        await #expect(throws: WebTargetCheck.Failure.self) { try await resolve() }
        #expect(probes == [saved.point])
    }

    @Test("A corrected link matches the raw live hit at the corrected position")
    func corrected() async throws {
        let transform = WebLinkPlacement.Transform(pid: 2, offset: 16)
        let placed = transform.corrected(frame)
        let result = try await WebControlRecovery.complete(
            [link(display)], display: display, logger: SimUseLogger(),
            list: { .init(elements: [visible(frame)]) }, transform: transform
        ) { point in
            point.x >= 24 && placed.contains(point) ? link(frame) : nil
        }
        let saved = try #require(result.search.interiors.first)
        #expect(saved.frame == placed && saved.rawFrame == frame)
        let check = WebTargetCheck(pids: [], display: display, interiors: [saved]) { point in
            placed.contains(point) ? link(frame) : nil
        }
        let point = try #require(try await check.point(for: target(placed)))
        #expect(point == saved.point)
        #expect(!frame.contains(point))
    }

    @Test("An empty box or a single hit without a verified interval cannot authorize input")
    func noInterval() async throws {
        let saved = WebLinkInterior(pid: 2, frame: frame, rawFrame: frame, point: CGPoint(x: 27, y: frame.midY))
        for hints in [[], [saved]] {
            var reads = 0
            let check = WebTargetCheck(pids: [2], display: display, interiors: hints) { p in
                reads += 1
                return p == saved.point ? link(frame) : nil
            }
            await #expect(throws: WebTargetCheck.Failure.self) { try await check.point(for: target(frame)) }
            #expect(reads <= (hints.isEmpty ? 5 : 4))
        }
        var reads = 0
        let check = WebTargetCheck(pids: [2], display: display) { _ in
            reads += 1
            throw URLError(.timedOut)
        }
        await #expect(throws: WebTargetCheck.Failure.self) { try await check.point(for: target(frame)) }
        #expect(reads == 1)
    }
}
