// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import SimUseCore

/// Frames, roles, lists and regions of pages that `ui` printed for real apps, without their text.
private struct Page: Decodable {
    struct Item: Decodable {
        let role: String
        let frame: [Int]
        let scope: Int
        let region: String

        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            role = try values.decode(String.self)
            frame = try (0..<4).map { _ in try values.decode(Int.self) }
            scope = try values.decode(Int.self)
            region = try values.decodeIfPresent(String.self) ?? "Content"
        }
    }

    let screen: [Int]
    let items: [Item]
    let suggestions: [Int]?
    /// Set when the page has panes: the one to swipe, or the choices in the error.
    let areas: [[Int]]?

    static func all() throws -> [Page] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/scroll-pages.json")
        return try JSONDecoder().decode([Page].self, from: Data(contentsOf: url))
    }

    var outline: Outline {
        let entries = items.enumerated().map { index, item in
            Outline.Entry(aliases: .init(at: index + 1, list: item.scope > 0 ? .init(scope: item.scope, index: index + 1) : nil),
                          role: item.role, label: "", frame: Self.frame(item.frame), region: .init(kind: item.region), states: [])
        }
        return Outline(text: "", entries: entries, screen: .init(x: 0, y: 0, width: screen[0], height: screen[1]), appLabel: "")
    }

    var region: ScrollRegion {
        var region = ScrollRegion()
        region.checkColumns = true
        region.suggestions = suggestions.map { [Self.frame($0).scrollRect.insetBy(dx: -50, dy: 0)] } ?? []
        return region
    }

    private static func frame(_ values: [Int]) -> Outline.Frame {
        .init(x: values[0], y: values[1], width: values[2], height: values[3])
    }
}

/// A page of an iPad or an open Duo. `swipes` keeps the start of each swipe.
private final class WideFixture {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let udid = UUID().uuidString
    var width = 951
    var region = ScrollRegion()
    var time = 0.0
    var swipes: [CGPoint] = []
    var pages: [[Outline.Entry]] = []

    init() { region.checkColumns = true }

    deinit { try? FileManager.default.removeItem(at: home) }

    static func entry(_ label: String, _ role: String = "Button", _ x: Int, _ y: Int, _ width: Int, _ height: Int, list: Int? = nil) -> Outline.Entry {
        .init(aliases: .init(at: 0, list: list.map { .init(scope: $0, index: 1) }), role: role, label: label,
              frame: .init(x: x, y: y, width: width, height: height), region: .init(kind: "Content"), states: [])
    }

    /// Three rows of four cells, 390 points wide.
    static func grid(_ name: String, x: Int) -> [Outline.Entry] {
        (0..<12).map { entry("\(name) \($0)", "Button", x + $0 % 4 * 100, 150 + $0 / 4 * 100, 90, 90) }
    }

    static func rows(_ name: String, x: Int, y: Int = 150, width: Int, count: Int = 5, list: Int? = nil) -> [Outline.Entry] {
        (0..<count).map { entry("\(name) \($0)", "Button", x, y + $0 * 60, width, 50, list: list) }
    }

    func run(_ arguments: [String]) async throws -> ScrollResult {
        try await ScrollEngine.run(
            try ScrollOptions.parse(arguments), udid: udid, quiet: 0.5, home: home, now: { self.time }, sleep: { self.time += $0 },
            fetch: { _ in
                let entries = self.pages[min(self.swipes.count, self.pages.count - 1)].enumerated().map { index, entry in
                    Outline.Entry(aliases: .init(at: index + 1, list: entry.aliases.list), role: entry.role, label: entry.label,
                                  frame: entry.frame, region: entry.region, states: [])
                }
                let outline = Outline(text: "screen", entries: entries, screen: .init(x: 0, y: 0, width: self.width, height: 669), appLabel: "Test")
                return ScrollScreen(outline: outline, payload: OutlineCache.makePayload(outline: outline, udid: self.udid, appPackage: "test"),
                                    region: self.region)
            },
            swipe: { start, _ in self.swipes.append(start) })
    }
}

struct ScrollColumnTests {
    private typealias F = WideFixture

    @Test func savedPagesKeepTheirAreaUnlessTheyHavePanes() throws {
        let pages = try Page.all()
        #expect(pages.filter { $0.screen[0] < 600 }.count == 109)
        #expect(pages.filter { $0.screen[0] >= 600 }.count == 76)
        for (index, page) in pages.enumerated() {
            let outline = page.outline
            let before = Result { try page.region.resolve(in: outline, requested: nil) }
            let after = Result { try page.region.choose(in: outline, direction: .down, requested: nil).area }
            let areas = (page.areas ?? []).map { $0.map(String.init).joined(separator: ",") }
            switch (before, after) {
            case (.success(let old), .success(let new)):
                let text = [new.minX, new.minY, new.width, new.height].map { String(Int($0)) }.joined(separator: ",")
                #expect(areas.isEmpty ? old == new : areas == [text], "page \(index)")
            case (_, .failure(let error as ScrollFailure)) where !areas.isEmpty:
                #expect(areas.count > 1 && areas.allSatisfy { error.hint?.contains("--in \($0)") == true }, "page \(index)")
            case (.failure(let old), .failure(let new)):
                #expect(old.localizedDescription == new.localizedDescription, "page \(index)")
            default: Issue.record("page \(index): \(before), \(after)")
            }
        }
    }

    /// The pages where the outline made a list of the links, one of the headings and one of the switches.
    @Test func savedPagesWithListsInOneColumnHaveOneArea() throws {
        let joined: [Int: CGRect] = [
            11: CGRect(x: 20, y: 200, width: 362, height: 478), 12: CGRect(x: 20, y: 114, width: 362, height: 540),
            31: CGRect(x: 20, y: 200, width: 847, height: 469), 55: CGRect(x: 16, y: 0, width: 350, height: 593),
            86: CGRect(x: 20, y: 256, width: 704, height: 764), 108: CGRect(x: 16, y: 286, width: 370, height: 539),
            128: CGRect(x: 16, y: 0, width: 370, height: 776), 135: CGRect(x: 24, y: 82, width: 358, height: 212),
            142: CGRect(x: 16, y: 286, width: 370, height: 539), 176: CGRect(x: 16, y: 125, width: 343, height: 213),
            178: CGRect(x: 16, y: 125, width: 343, height: 213),
        ]
        for (index, page) in try Page.all().enumerated() {
            let outline = page.outline
            let rows = page.region.joinedRows(in: outline)
            guard let area = joined[index] else {
                // Two panes also have more than one list, but no area.
                #expect(rows.isEmpty || page.areas != nil, "page \(index)")
                continue
            }
            #expect(try page.region.resolve(in: outline, requested: nil) == area, "page \(index)")
            for direction in [ScrollDirection.up, .down] {
                let (start, end) = try ScrollRegion.stroke(in: area, direction: direction, rows: rows)
                #expect(rows.contains { $0.contains(start) } && area.contains(end), "page \(index)")
                #expect(abs(start.y - end.y) > area.height * 0.4, "page \(index)")
            }
        }
    }

    @Test(arguments: ["mixed", "above each other", "cut row", "tall cut row", "beside each other", "partly beside each other"], [402, 951])
    func listsInOneColumnAreOneArea(_ order: String, width: Int) throws {
        let first = F.rows("Link", x: 20, y: 100, width: 300, count: 3, list: 1)
        let second = switch order {
        case "mixed": F.rows("Switch", x: 30, y: 160, width: 280, count: 5, list: 2)
        case "above each other": F.rows("Switch", x: 30, y: 400, width: 280, count: 5, list: 2)
        // The last link ends at 270, and only its first points are visible above the second view.
        case "cut row": F.rows("Switch", x: 30, y: 268, width: 280, count: 5, list: 2)
        case "tall cut row": F.rows("Switch", x: 30, y: 224, width: 280, count: 5, list: 2).map { row in
            F.entry(row.label, row.role, 30, 224 + (row.frame.y - 224) / 3, 280, 16, list: 2)
        }
        case "beside each other": F.rows("Switch", x: 330, y: 100, width: 60, count: 5, list: 2)
        default: F.rows("Switch", x: 250, y: 400, width: 150, count: 5, list: 2)
        }
        let outline = Outline(text: "", entries: first + second, screen: .init(x: 0, y: 0, width: width, height: 874), appLabel: "")
        let area = try? ScrollRegion().resolve(in: outline, requested: nil)
        switch (order, width) {
        case ("mixed", _): #expect(area == CGRect(x: 20, y: 100, width: 300, height: 350))
        case ("above each other", 402): #expect(area == CGRect(x: 20, y: 100, width: 300, height: 590))
        case ("cut row", 402), ("tall cut row", 402): #expect(area != nil)
        default: #expect(area == nil)
        }
    }

    /// `ui` numbers the lists from top to bottom, but their order in a dictionary changes with each run.
    @Test(arguments: [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]])
    func theOrderOfTheListsDoesNotMatter(_ order: [Int]) {
        func rows(_ tops: [CGFloat]) -> [CGRect] { tops.map { CGRect(x: 20, y: $0, width: 300, height: 50) } }
        // The third list is a row over the edge between the first two. It is between no two rows of one list.
        let apart = [rows([100, 160, 280]), rows([220, 340, 400]), rows([250])]
        #expect(!ScrollRegion.areMixed(order.map { apart[$0] }))
        // The headings join the links and the switches, which are not mixed with each other.
        let headings = [rows([160, 220]), rows([340, 400]), rows([100, 280, 460])]
        #expect(ScrollRegion.areMixed(order.map { headings[$0] }))
    }

    /// One swipe would start in the space between the lists, the other on a heading.
    @Test(arguments: ["StaticText", "Heading"])
    func aSwipeOnJoinedListsStartsOnARow(_ role: String) async throws {
        let fixture = F()
        fixture.width = 402
        // The area is 100 to 700, so a swipe down would start at 550.
        let page = F.rows("Upper", x: 20, y: 100, width: 300, count: 6, list: 1)
            + [F.entry("Title", role, 20, 520, 300, 60, list: role == "Heading" ? 3 : nil)]
            + F.rows("Lower", x: 20, y: 590, width: 300, count: 2, list: 2)
        fixture.pages = [page, page + [F.entry("Goal", "Button", 20, 460, 300, 40)]]
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == 1)
        #expect(fixture.swipes == [CGPoint(x: 170, y: 598)])
    }

    /// The only rows are near the edge where the swipe ends.
    @Test(arguments: ScrollDirection.allCases)
    func aSwipeOnJoinedListsStaysInTheArea(_ direction: ScrollDirection) throws {
        let area = CGRect(x: 20, y: 100, width: 360, height: 774)
        let row = switch direction {
        case .up: CGRect(x: 20, y: 730, width: 360, height: 144)
        case .down: CGRect(x: 20, y: 100, width: 360, height: 144)
        case .left: CGRect(x: 320, y: 100, width: 60, height: 774)
        case .right: CGRect(x: 20, y: 100, width: 60, height: 774)
        }
        let (start, end) = try ScrollRegion.stroke(in: area, direction: direction, rows: [row])
        #expect(row.contains(start) && area.contains(end) && start != end)

        // Without joined lists, a small area keeps its points near the edge.
        let small = try ScrollRegion.stroke(in: CGRect(x: 0, y: 0, width: 24, height: 24), direction: direction)
        #expect([small.0.x, small.0.y, small.1.x, small.1.y].sorted() == [6, 12, 12, 18])
    }

    @Test func aGridBesideAnEmptyPaneScrolls() async throws {
        let fixture = F()
        let empty = F.entry("Nothing selected", "StaticText", 567, 300, 166, 40)
        // The last page alone no longer shows a grid.
        fixture.pages = [F.grid("A", x: 15) + [empty], F.grid("B", x: 15) + [empty], [F.entry("Goal", "Button", 15, 150, 90, 90), empty]]
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == 2)
        #expect(fixture.swipes.allSatisfy { $0.x == 210 })
    }

    @Test(arguments: [0, 1])
    func theErrorForTwoPanesHasAnAreaForEach(_ choice: Int) async throws {
        let fixture = F()
        let first = [F.entry("Clear", "Button", 260, 60, 20, 20)] + F.rows("Row", x: 20, width: 280, list: 1) + F.rows("Option", x: 340, width: 500)
        fixture.pages = [first]
        let error = await #expect(throws: ScrollFailure.self) { try await fixture.run(["down", "--until", "Goal"]) }
        #expect(fixture.swipes.isEmpty)
        let hint = try #require(error?.hint)
        #expect(hint == #"Choose one part: --in 20,0,280,669 (with "Row 0") or --in 340,0,500,669 (with "Option 0")."#)

        let areas = hint.components(separatedBy: "--in ").dropFirst().map { String($0.prefix { $0 != " " }) }
        fixture.pages = [first, first + [F.entry("Goal", "Button", [20, 340][choice], 500, 200, 50)]]
        let result = try await fixture.run(["down", "--until", "Goal", "--in", areas[choice]])
        #expect(result.scrolls == 1)
        #expect(fixture.swipes.map(\.x) == [[160, 590][choice]])
    }

    @Test func aVisibleTargetInAnyPaneNeedsNoSwipe() async throws {
        for other in [[F.entry("Goal", "StaticText", 567, 300, 166, 40)], F.rows("Goal", x: 500, width: 300)] {
            let fixture = F()
            fixture.pages = [F.grid("A", x: 15) + other]
            let result = try await fixture.run(["down", "--until", other[0].label])
            #expect(result.scrolls == 0)
            #expect(fixture.swipes.isEmpty)
        }
    }

    /// The pane is clear, but not which of its lists must move. The last upper row ends at 320, and
    /// has its full frame also when the second list cuts it off.
    @Test(arguments: [390, 318, 285])
    func twoListsInTheOnlyPaneStayAnError(_ lowerTop: Int) async throws {
        let fixture = F()
        let page = F.rows("Upper", x: 20, y: 90, width: 280, count: 4, list: 1) + F.rows("Lower", x: 20, y: lowerTop, width: 280, count: 4, list: 2)
            + [F.entry("Text", "StaticText", 570, 300, 180, 40)]
        fixture.pages = [page, page + [F.entry("Goal", "Button", 20, 330, 280, 40)]]
        let error = await #expect(throws: ScrollFailure.self) { try await fixture.run(["down", "--until", "Goal"]) }
        #expect(error?.errorDescription == "scroll_region: Cannot choose a safe scroll area.")
        #expect(fixture.swipes.isEmpty)

        let result = try await fixture.run(["down", "--until", "Goal", "--in", "20,90,280,290"])
        #expect(result.scrolls == 1)
        #expect(fixture.swipes == [CGPoint(x: 160, y: 235 + 290 * 0.25)])
    }

    @Test func twoListsOfOneWidthAreTwoPanes() async throws {
        let fixture = F()
        fixture.pages = [F.rows("Left", x: 20, width: 280, list: 1) + F.rows("Right", x: 560, width: 280, list: 2)]
        let error = await #expect(throws: ScrollFailure.self) { try await fixture.run(["down"]) }
        #expect(error?.hint == #"Choose one part: --in 20,0,280,669 (with "Left 0") or --in 560,0,280,669 (with "Right 0")."#)
        #expect(fixture.swipes.isEmpty)
    }

    /// As on a page without panes, one clear list is the only place to search.
    @Test func aTargetBesideTheOnlyListDoesNotCount() async throws {
        let fixture = F()
        let page = F.rows("Row", x: 20, width: 280, list: 1) + [F.entry("Goal", "StaticText", 570, 300, 180, 40)]
        fixture.pages = [page, page + [F.entry("Goal", "Button", 20, 330, 280, 40)]]
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == 1)
        #expect(fixture.swipes.map(\.x) == [160])
    }

    /// The cells of both panes also have one size.
    @Test func aBarAcrossTwoPanesDoesNotJoinThem() async throws {
        let fixture = F()
        fixture.pages = [[F.entry("Tab", "RadioButton", 300, 30, 300, 40)] + F.grid("A", x: 15) + F.grid("B", x: 500)
            + [F.entry("Toolbar", "Button", 300, 600, 300, 40)]]
        let error = await #expect(throws: ScrollFailure.self) { try await fixture.run(["down"]) }
        #expect(error?.hint == #"Choose one part: --in 15,0,390,669 (with "A 0") or --in 500,0,390,669 (with "B 0")."#)
    }

    @Test func aFixedMenuBesideAFullPaneIsNotAChoice() async throws {
        let fixture = F()
        let texts = (0..<5).map { F.entry("Text \($0)", "StaticText", 340, 100 + $0 * 90, 500 - $0 * 10, 80) }
        fixture.pages = [F.rows("Menu", x: 20, width: 280, count: 3) + texts]
        let error = await #expect(throws: ScrollFailure.self) { try await fixture.run(["down"]) }
        #expect(error?.hint?.contains("--in 340,0,500,669 (with \"Text 0\")") == true)
        #expect(fixture.swipes.isEmpty)
    }

    @Test(arguments: ["narrow screen", "not checked", "container", "image before each row", "button after the rows", "suggestions", "side bar", "sideways"])
    func onePaneKeepsTheOldArea(_ reason: String) async throws {
        let fixture = F()
        var page = F.grid("A", x: 100)
        switch reason {
        case "narrow screen":
            fixture.width = 599
            page.append(F.entry("Empty", "StaticText", 500, 300, 99, 40))
        case "not checked":
            fixture.region.checkColumns = false
            page.append(F.entry("Empty", "StaticText", 567, 300, 166, 40))
        case "container":
            fixture.region.containers = [CGRect(x: 0, y: 0, width: 951, height: 669)]
            page.append(F.entry("Empty", "StaticText", 567, 300, 166, 40))
        case "image before each row": page += (0..<3).map { F.entry("Image", "Image", 20, 150 + $0 * 100, 67, 67) }
        case "button after the rows": page.append(F.entry("Add", "Button", 805, 600, 46, 46))
        case "sideways": page.append(F.entry("Empty", "StaticText", 567, 300, 166, 40))
        case "suggestions":
            // Without the setting, the suggestions of the keyboard look like three panes.
            fixture.region.suggestions = [CGRect(x: 100, y: 610, width: 820, height: 44)]
            page += (0..<3).map { F.entry("Word \($0)", "Button", 500 + $0 * 140, 610, 130, 44) }
        default:
            page += (0..<4).map { index in
                Outline.Entry(aliases: .init(at: 0), role: "Button", label: "Bar", frame: .init(x: 800, y: index * 60, width: 140, height: 50),
                              region: .init(kind: "Trailing"), states: [])
            }
        }
        fixture.pages = [page, F.grid("B", x: 100)]
        _ = try await fixture.run([reason == "sideways" ? "right" : "down"])
        #expect(fixture.swipes.map(\.x) == [CGFloat(fixture.width) * (reason == "sideways" ? 0.75 : 0.5)])
    }
}

extension ScrollColumnTests {
    @Test func controlClearanceOnSavedPages() throws {
        var unchanged = 0
        var extended: [Int] = []
        var refused: [Int] = []
        for (index, page) in try Page.all().enumerated() {
            var region = page.region
            region.controlRoles = ["Button", "Link", "RadioButton", "TextField", "TextArea", "PopUpButton", "Slider"]
            let outline = page.outline
            guard let area = try? region.choose(in: outline, direction: .down, requested: nil).area else { continue }
            let stroke = try ScrollRegion.stroke(in: area, direction: .down, rows: region.joinedRows(in: outline))
            do {
                let (start, end) = try region.plannedStroke(
                    in: area, direction: .down, rows: region.joinedRows(in: outline), outline: outline)
                #expect(start == stroke.0 && area.contains(end) && start.y > end.y, "page \(index)")
                if end == stroke.1 { unchanged += 1 } else { extended.append(index) }
                for row in outline.entries where region.controlRoles.contains(row.role) && row.frame.scrollRect.contains(start) {
                    #expect(row.frame.scrollRect.minY - end.y >= 80, "page \(index)")
                }
            } catch let error as ScrollFailure {
                #expect(error.errorDescription?.hasPrefix("scroll_region") == true)
                refused.append(index)
            }
        }
        #expect(unchanged == 163)
        #expect(extended == [78, 101])
        #expect(refused == [1, 24, 52, 66, 70, 94, 117, 120, 133, 148])
    }
}
