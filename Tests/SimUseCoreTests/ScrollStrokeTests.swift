// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import SimUseCore

struct ScrollStrokeTests {
    private let area = CGRect(x: 20, y: 20, width: 156, height: 156)

    private func row(_ y: Int, _ height: Int, role: String = "Button", horizontal: Bool = false) -> Outline.Entry {
        let frame = horizontal ? Outline.Frame(x: y, y: 20, width: height, height: 156)
                               : Outline.Frame(x: 20, y: y, width: 156, height: height)
        return .init(aliases: .init(at: 1), role: role, label: "", frame: frame, region: .init(kind: "Content"), states: [])
    }

    private func plan(
        _ entries: [Outline.Entry], _ direction: ScrollDirection = .down, rows: [CGRect] = [], correction: ScrollFailure? = nil
    ) throws -> (CGPoint, CGPoint) {
        var region = ScrollRegion()
        region.controlRoles = ["Button", "Link"]
        let outline = Outline(text: "", entries: entries, screen: .init(x: 0, y: 0, width: 300, height: 300), appLabel: "")
        return try region.plannedStroke(in: area, direction: direction, rows: rows, outline: outline, correction: correction)
    }

    @Test func aClippedRowDoesNotChangeTheAxis() throws {
        let narrow = CGRect(x: 20, y: 124, width: 10, height: 52)
        let (a, b) = try plan([row(124, 52)], rows: [narrow])
        #expect(a == CGPoint(x: 25, y: 137))
        #expect(b == CGPoint(x: 25, y: 44))
    }

    @Test(arguments: ScrollDirection.allCases)
    func threeLinks(_ direction: ScrollDirection) throws {
        let horizontal = direction == .left || direction == .right
        let rows = [20, 72, 124].map { row($0, 52, role: "Link", horizontal: horizontal) }
        let (a, b) = try plan(rows, direction)
        let backwards = direction == .down || direction == .right
        #expect((horizontal ? a.x : a.y) == (backwards ? 137 : 59))
        #expect((horizontal ? b.x : b.y) == (backwards ? 44 : 152))
        #expect(area.contains(a) && area.contains(b))
    }

    @Test func theOuterControlSetsTheReleasePoint() throws {
        #expect(try plan([row(135, 40), row(112, 64)]).1.y == 32)
        #expect(try plan([row(139, 35)]).1.y == 59)
        #expect(try plan([row(20, 156, role: "StaticText")]).1.y == 59)
    }

    @Test(arguments: ["Heading", "StaticText"])
    func startsOnTextOnlyAsALastResort(_ role: String) throws {
        var rows = [row(20, 44), row(100, 76)]
        #expect(throws: ScrollFailure.self) { try plan(rows) }
        rows.append(row(64, 36, role: role))
        let (a, b) = try plan(rows)
        #expect(a == CGPoint(x: 98, y: 82))
        #expect(b == CGPoint(x: 98, y: 32))
        rows.append(row(64, 36, role: "Link"))
        #expect(throws: ScrollFailure.self) { try plan(rows) }
    }

    @Test(arguments: [ScrollDirection.down, .right])
    func textMustContainTheStartAndClearNearbyControls(_ direction: ScrollDirection) throws {
        let horizontal = direction == .right
        func middle(_ role: String, _ start: Int, _ size: Int) -> Outline.Entry {
            let frame = horizontal ? Outline.Frame(x: 64, y: start, width: 36, height: size)
                                   : Outline.Frame(x: start, y: 64, width: size, height: 36)
            return .init(aliases: .init(at: 1), role: role, label: "", frame: frame, region: .init(kind: "Content"), states: [])
        }
        let rows = [row(20, 44, horizontal: horizontal), row(100, 76, horizontal: horizontal)]
        // The swipe line is at 98. A text frame ending there excludes the point.
        #expect(throws: ScrollFailure.self) { try plan(rows + [middle("StaticText", 20, 78)], direction) }
        let text = rows + [middle("StaticText", 20, 79)]
        for start in [100, 106] {
            #expect(throws: ScrollFailure.self) { try plan(text + [middle("Button", start, 60)], direction) }
        }
        let (a, _) = try plan(text + [middle("Button", 107, 60)], direction)
        #expect(a == (horizontal ? CGPoint(x: 82, y: 98) : CGPoint(x: 98, y: 82)))
    }

    @Test func anUnsafeCorrectionKeepsTheOriginalFailure() {
        let blocked = ScrollFailure("scroll_obscured: covered", "Choose another area.")
        let error = #expect(throws: ScrollFailure.self) { try plan([row(100, 40)], correction: blocked) }
        #expect(error?.errorDescription == blocked.errorDescription)
    }
}
