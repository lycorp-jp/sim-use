// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import SimUseCore

private final class ScrollFixture {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let udid = UUID().uuidString
    var time = 0.0
    var sent = 0
    var failAfterSend = false
    var changeApp = false
    var transient: String?
    var hasCover = false
    var coverX = 130
    var lastDistance = 0.0
    var readTime = 0.0
    var afterSwipeReadTime: Double?
    var reads = [0]
    var changing = false
    var pages = [["First"], ["Second"], ["Goal"]]
    var region = ScrollRegion()
    /// The list of each row, or 0.
    var lists: [Int] = []
    var listsAfterSwipe: [Int]?
    var hidesKeyboard = false
    var bar: Outline.Entry?
    var barAfterSwipe: Outline.Entry?
    /// Lists that are not in one column make the area to scroll ambiguous.
    var twoColumns = false
    var isPartial = false

    deinit { try? FileManager.default.removeItem(at: home) }

    static func bar(_ role: String, x: Int, y: Int, region: String = "Content", height: Int = 20, resourceId: String? = nil) -> Outline.Entry {
        .init(aliases: .init(at: 9), role: role, label: "Goal", frame: .init(x: x, y: y, width: 60, height: height),
              region: .init(kind: region), states: [], resourceId: resourceId)
    }

    func screen(_ names: [String], deep: String? = nil) -> ScrollScreen {
        let lists = sent > 0 ? listsAfterSwipe ?? lists : lists
        var entries = names.enumerated().map { index, name in
            Outline.Entry(aliases: .init(at: index + 1, list: lists.indices.contains(index) ? lists[index] == 0 ? nil : .init(scope: lists[index], index: 1)
                                             : hasCover ? .init(scope: 1, index: index + 1) : nil), role: "Button", label: name,
                          frame: .init(x: twoColumns && index % 2 == 1 ? 210 : 10, y: index * 50 + 100, width: 100, height: 40),
                          region: .init(kind: "Content"), states: [], uniqueId: name, deep: name == deep ? true : nil)
        }
        if let bar = sent > 0 ? barAfterSwipe ?? bar : bar { entries.append(bar) }
        if hasCover {
            entries.append(.init(aliases: .init(at: entries.count + 1), role: "Button", label: "Toolbar",
                                 frame: .init(x: coverX, y: 265, width: 50, height: 20),
                                 region: .init(kind: "Bottom"), states: []))
        }
        let outline = Outline(text: "screen", entries: entries, screen: .init(x: 0, y: 0, width: 400, height: 800), appLabel: "Test")
        let payload = OutlineCache.makePayload(outline: outline, udid: udid,
                                               appPackage: changeApp && sent > 0 ? "other" : "test")
        var region = region
        if hidesKeyboard, sent > 0 { region.keyboard = nil }
        return ScrollScreen(outline: outline, payload: payload, region: region, partial: isPartial)
    }

    func run(_ arguments: [String], defaultTimeout: Double = 15) async throws -> ScrollResult {
        let options = try ScrollOptions.parse(arguments)
        return try await ScrollEngine.run(
            options, udid: udid, quiet: 0.5, home: home, defaultTimeout: defaultTimeout, now: { self.time }, sleep: { self.time += $0 },
            fetch: { _ in
                self.reads[self.sent] += 1
                self.time += self.sent == 0 ? self.readTime : self.afterSwipeReadTime ?? self.readTime
                if self.changing && self.sent > 0 { return self.screen(["Frame \(self.reads[self.sent])"]) }
                if self.sent > 0 && self.failAfterSend { throw CocoaError(.fileReadUnknown) }
                if self.sent == 1, let transient = self.transient {
                    self.transient = nil
                    return self.screen([transient])
                }
                return self.screen(self.pages[min(self.sent, self.pages.count - 1)])
            },
            swipe: { start, end in
                self.sent += 1
                self.reads.append(0)
                self.lastDistance = abs(start.y - end.y)
            })
    }
}

struct ScrollEngineTests {
    @Test func validation() throws {
        for args in [["down", "--element-type", "Button"], ["up", "--max-scrolls", "4"],
                     ["up", "--in", "0,2,3,-4"], ["down", "--in", "0,2,,4"],
                     ["down", "--until-label-regex", "["], ["down", "--until", "X", "--timeout", "nan"]] {
            #expect(throws: (any Error).self) { try ScrollOptions.parse(args) }
        }
        let options = try ScrollOptions.parse(["up", "--until", "id=Name", "--until-id", "key", "--element-type", "Button"])
        #expect(options.selector == WaitSelector(id: "key", label: "id=Name", elementType: "Button"))
    }

    @Test func visibleDuplicatesNeedNoGesture() async throws {
        let fixture = ScrollFixture()
        fixture.pages = [["Goal", "Goal"]]
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(fixture.sent == 0)
        #expect(result.settle == nil)
        #expect(result.matches.map(\.aliases.at) == [1, 2])
        let table = try OutlineCache.read(udid: fixture.udid, home: fixture.home)
        #expect(table.entries.map(\.aliases.at) == [1, 2])
    }

    @Test func aVisibleTargetNeedsNoClearArea() async throws {
        let fixture = ScrollFixture()
        fixture.twoColumns = true
        fixture.lists = [1, 2, 3]
        fixture.pages = [["Sound", "Theme", "Goal"]]
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == 0)
        #expect(fixture.sent == 0)
        #expect(result.matches.map(\.aliases.at) == [3])
        #expect(try OutlineCache.read(udid: fixture.udid, home: fixture.home).entries.count == 3)
    }

    /// The target is a text below the last row, so it is outside the area for the swipe.
    @Test(arguments: [0, 1], [1, 2])
    func aTargetBelowJoinedListsCounts(_ scrolls: Int, listsAtTheEnd: Int) async throws {
        guard scrolls == 1 || listsAtTheEnd == 2 else { return }
        let fixture = ScrollFixture()
        fixture.lists = [1, 1, 2, 2]
        fixture.listsAfterSwipe = listsAtTheEnd == 1 ? [1, 1, 1, 1] : nil
        let last = ["Theme", "Size", "Color", "Mode", "Goal"]
        fixture.pages = scrolls == 0 ? [last] : [["Sound", "Theme", "Size", "Color"], last]
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == scrolls)
        #expect(fixture.sent == scrolls)
        #expect(result.matches.map(\.outsideList) == [scrolls == 0 ? true : nil])
    }

    /// The first screen has one list, so its toolbar does not count. A second list changes nothing.
    /// The other bars come or move while the page scrolls.
    @Test(arguments: ["stays", "NavBar", "Toolbar", "TabBar", "beside the rows"])
    func aBarOutsideJoinedListsDoesNotCount(_ bar: String) async throws {
        let fixture = ScrollFixture()
        fixture.hasCover = bar == "stays"
        fixture.lists = [1, 1]
        fixture.listsAfterSwipe = [1, 1, 2, 2]
        if bar != "stays" {
            fixture.barAfterSwipe = .init(aliases: .init(at: 9), role: "Button", label: "Toolbar",
                                          frame: .init(x: bar == "beside the rows" ? 200 : 20, y: 40, width: 60, height: 20),
                                          region: .init(kind: bar == "beside the rows" ? "Top" : bar), states: [])
        }
        fixture.pages = [["A", "B"], ["B", "C", "D", "E"], ["C", "D", "E", "F"]]
        let error = await #expect(throws: ScrollFailure.self) {
            try await fixture.run(["down", "--until", "Toolbar", "--max-scrolls", "2"])
        }
        #expect(error?.errorDescription?.hasPrefix("scroll_limit") == true)
    }

    @Test(arguments: ["absent", "off the screen", "obscured", "behind the keyboard", "different panels", "no target"])
    func anUnclearAreaStillFails(_ reason: String) async throws {
        let fixture = ScrollFixture()
        fixture.twoColumns = true
        fixture.lists = [1, 2, 3]
        fixture.pages = [["Sound", "Theme", "Goal"]]
        var arguments = ["down", "--until", "Goal"]
        switch reason {
        case "absent": arguments[2] = "Other"
        case "off the screen":
            fixture.lists = (1...16).map { $0 }
            fixture.pages = [(1...15).map { "Row \($0)" } + ["Goal"]]
        case "obscured":
            // The target is at y 250 to 290, near the keyboard, and a fixed control is next to it.
            fixture.hasCover = true
            fixture.lists = [1, 2, 3, 4]
            fixture.pages = [["Sound", "Theme", "Size", "Goal"]]
            fixture.region.checkEdgeBands = true
            fixture.region.keyboard = CGRect(x: 0, y: 300, width: 400, height: 500)
        case "behind the keyboard": fixture.region.keyboard = CGRect(x: 0, y: 210, width: 400, height: 590)
        case "different panels":
            fixture.region.panels = [CGRect(x: 0, y: 0, width: 200, height: 800), CGRect(x: 200, y: 0, width: 200, height: 800)]
        default: arguments = ["down"]
        }
        let error = await #expect(throws: ScrollFailure.self) { try await fixture.run(arguments) }
        #expect(error?.errorDescription?.hasPrefix("scroll_region") == true)
        #expect(fixture.sent == 0)
    }

    @Test func aTargetThatScrollsBelowTheOnlyListCounts() async throws {
        let fixture = ScrollFixture()
        fixture.lists = [1, 1, 1]
        fixture.listsAfterSwipe = [1, 1]
        fixture.pages = [["A", "B", "C"], ["B", "C", "Goal"]]
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == 1)
        #expect(result.matches.map(\.outsideList) == [nil])
    }

    /// A swipe on a short list that does not scroll can tap the row where it starts.
    @Test func aVisibleTargetOutsideTheOnlyListNeedsNoSwipe() async throws {
        let fixture = ScrollFixture()
        fixture.lists = [1, 1]
        fixture.pages = [["First", "Second", "Goal"]]
        let arguments = ["down", "--until", "Goal"]
        let result = try await fixture.run(arguments)
        #expect(fixture.sent == 0)
        #expect(result.matches.map(\.outsideList) == [true])
        #expect(try result.output(for: .parse(arguments)).stdout.hasPrefix(#"Found @3 Button "Goal" outside the list after 0 scrolls down."#))
        let json = { String(decoding: try JSONEncoder().encode($0 as ScrollResult), as: UTF8.self) }
        #expect(try json(result).contains(#""outsideList":true"#))
        fixture.lists = [1, 1, 1]
        #expect(try await !json(fixture.run(arguments)).contains("outsideList"))
    }

    /// The first page has a title "Goal" above the list. A row with the same name is visible, or comes later.
    @Test(arguments: ["visible", "later", "later, --in"])
    func aRowWithTheNameOfTheTitle(_ row: String) async throws {
        let fixture = ScrollFixture()
        fixture.lists = [0, 1, 1]
        fixture.pages = [["Goal", "A", row == "visible" ? "Goal" : "B"], ["A", "B", "Goal"]]
        let result = try await fixture.run(["down", "--until", "Goal"] + (row == "later, --in" ? ["--in", "0,145,200,200"] : []))
        #expect(result.scrolls == (row == "later, --in" ? 1 : 0))
        #expect(result.matches.map(\.frame.y) == [row == "later" ? 100 : 200])
        #expect(result.matches.map(\.outsideList) == [row == "later" ? true : nil])
    }

    /// The bar is there from the start or comes later. After the swipe, the full frame of a row that is cut off covers it.
    @Test(arguments: ["NavBar", "Toolbar", "TabBar", "a tab", "beside the rows", "a container"], [false, true])
    func aBarOutsideTheOnlyListDoesNotCount(_ bar: String, comesLater: Bool) async throws {
        let fixture = ScrollFixture()
        fixture.lists = [1, 1, 1]
        fixture.listsAfterSwipe = [1, 1, 1, 1]
        fixture.pages = [["A", "B", "C"], ["B", "C", "D", "E"]]
        let entry = ScrollFixture.bar(bar == "a tab" ? "RadioButton" : "Button", x: bar == "beside the rows" ? 200 : 20, y: 265,
                                      region: ["NavBar", "Toolbar", "TabBar"].contains(bar) ? bar : "Group")
        if comesLater { fixture.barAfterSwipe = entry } else { fixture.bar = entry }
        if bar == "a container" { fixture.region.containers = [CGRect(x: 0, y: 100, width: 200, height: 150)] }
        let error = await #expect(throws: ScrollFailure.self) { try await fixture.run(["down", "--until", "Goal"]) }
        #expect(error?.errorDescription?.hasPrefix("scroll_end") == true)
        #expect(fixture.sent == 2)
    }

    @Test func aTabBelowJoinedListsDoesNotCountOnTheFirstScreen() async throws {
        let fixture = ScrollFixture()
        fixture.lists = [1, 2, 1, 2]
        fixture.pages = [["A", "B", "C", "D"]]
        fixture.bar = ScrollFixture.bar("RadioButton", x: 20, y: 400, region: "Group")
        let error = await #expect(throws: ScrollFailure.self) { try await fixture.run(["down", "--until", "Goal"]) }
        #expect(error?.errorDescription?.hasPrefix("scroll_no_movement") == true)
    }

    /// The last row can have a label or a switch of another list at the same height.
    @Test func aVisibleRowAtTheEndOfJoinedListsNeedsNoSwipe() async throws {
        let fixture = ScrollFixture()
        fixture.lists = [1, 2, 1, 2]
        fixture.pages = [["A", "B", "C", "Goal"]]
        fixture.hasCover = true
        fixture.coverX = 50
        fixture.region.checkEdgeBands = true
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == 0)
        #expect(result.matches.map(\.outsideList) == [nil])
    }

    /// A segment of a control between two rows has the role of a tab.
    @Test func aSegmentBetweenTheRowsCounts() async throws {
        let fixture = ScrollFixture()
        fixture.lists = [1, 1]
        fixture.pages = [["A", "B"]]
        fixture.bar = ScrollFixture.bar("RadioButton", x: 20, y: 142, region: "Content", height: 6)
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == 0)
        #expect(result.matches.map(\.outsideList) == [nil])
    }

    /// The new row has the frame and the label of the old one. Without a list, the whole screen is searched as before.
    @Test(arguments: [[], [1, 1]])
    func anotherResourceIDIsAnotherElement(lists: [Int]) async throws {
        let fixture = ScrollFixture()
        fixture.lists = lists
        fixture.pages = [["A", "B"], ["B", "C"]]
        fixture.bar = ScrollFixture.bar("Button", x: 20, y: 200, resourceId: "open_a")
        fixture.barAfterSwipe = ScrollFixture.bar("Button", x: 20, y: 200, resourceId: "open_b")
        let result = try await fixture.run(["down", "--until-id", "open_b"])
        #expect(result.scrolls == 1)
        #expect(result.matches.count == 1)
    }

    /// The rules for bars and for elements around the rows need rows.
    @Test(arguments: ["RadioButton", "Button"], [0, 1])
    func aPageWithoutAListIsSearchedAsAWhole(_ role: String, scrolls: Int) async throws {
        let fixture = ScrollFixture()
        fixture.pages = [["A", "B"], ["B", "C"]]
        let bar = ScrollFixture.bar(role, x: 20, y: 400, region: role == "Button" ? "Toolbar" : "Group")
        if scrolls == 0 { fixture.bar = bar } else { fixture.barAfterSwipe = bar }
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == scrolls)
        #expect(result.matches.map(\.outsideList) == [nil])
    }

    /// The first swipe hides the keyboard, but the list has nowhere to move.
    @Test func aRowBehindTheKeyboardCountsWhenTheKeyboardGoes() async throws {
        let fixture = ScrollFixture()
        fixture.lists = [1, 1, 1, 1]
        fixture.pages = [["A", "B", "C", "Goal"]]
        fixture.region.keyboard = CGRect(x: 0, y: 240, width: 400, height: 560)
        fixture.hidesKeyboard = true
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == 1)
        #expect(result.matches.map(\.outsideList) == [nil])
    }

    @Test func publishesOnlyFinalNumbers() async throws {
        let fixture = ScrollFixture()
        let old = fixture.screen(["First", "Second", "Third"])
        try OutlineCache.writePayload(old.payload, udid: fixture.udid, home: fixture.home)
        let result = try await fixture.run(["down", "--until-id", "Goal"])
        #expect(result.scrolls == 2)
        #expect(result.settle?.aliasesUsable == true)
        #expect(result.matches.map(\.aliases.at) == [4])
        let table = try OutlineCache.read(udid: fixture.udid, home: fixture.home)
        #expect(table.entries.map(\.aliases.at) == [4])
    }

    @Test func aMatchInMotionDoesNotCount() async throws {
        let fixture = ScrollFixture()
        fixture.transient = "Goal"
        let result = try await fixture.run(["down", "--until", "Goal"])
        #expect(result.scrolls == 2)
        #expect(result.matches.first?.label == "Goal")
    }

    @Test func aPartialPollCannotFinishTheScroll() async throws {
        let fixture = ScrollFixture()
        let initial = fixture.screen(["First"])
        let payload = OutlineCache.makePayload(outline: initial.outline, udid: fixture.udid, deepRead: .on)
        try OutlineCache.writePayload(payload, udid: fixture.udid, home: fixture.home)
        let options = try ScrollOptions.parse(["down", "--until", "Goal", "--max-scrolls", "1"])
        var modes: [DeepReadMode] = []
        let result = try await ScrollEngine.run(
            options, udid: fixture.udid, quiet: 0.5, home: fixture.home,
            now: { fixture.time }, sleep: { fixture.time += $0 },
            fetch: { read in
                fixture.time += 0.3
                var names = ["First"]
                if fixture.sent > 0 {
                    modes.append(read.mode)
                    names = modes.count == 1 ? ["A"] : ["B"]
                    if modes.count > 1 && read.mode == .on { names.append("Goal") }
                }
                let page = fixture.screen(names, deep: "Goal")
                let report = DeepReadReport(mode: read.mode, signals: [], outcome: read.mode == .off ? .notRead : .read)
                return read.screen(outline: page.outline, udid: fixture.udid, region: page.region,
                                   orientation: nil, appPackage: "test", processID: nil, report: report)
            },
            swipe: { _, _ in fixture.sent += 1 })
        #expect(modes == [.off, .on, .off, .on])
        #expect(fixture.sent == 1)
        let number = try #require(result.matches.first?.aliases.at)
        let table = try OutlineCache.read(udid: fixture.udid, home: fixture.home)
        #expect(table.deepRead == .on)
        #expect(table.entries.first(where: { $0.aliases.at == number })?.label == "Goal")
    }

    @Test(arguments: ["up", "down"])
    func aNeighbouringColumnDoesNotCoverTheTarget(_ direction: String) async throws {
        let fixture = ScrollFixture()
        fixture.pages = [["A", "B", "C", "Goal"]]
        fixture.hasCover = true
        fixture.coverX = 200
        fixture.region.checkEdgeBands = true
        let result = try await fixture.run([direction, "--until", "Goal", "--in", "0,0,200,290"])
        #expect(fixture.sent == 0)
        #expect(result.matches.first?.label == "Goal")
    }

    @Test func anOutsideCentreDoesNotMatch() async throws {
        let fixture = ScrollFixture()
        fixture.pages = [["A", "Goal"], ["Goal", "B"]]
        let result = try await fixture.run(["down", "--until", "Goal", "--in", "0,80,200,80"])
        #expect(result.scrolls == 1)
        let number = try #require(result.matches.first?.aliases.at)
        let table = try OutlineCache.read(udid: fixture.udid, home: fixture.home)
        #expect(table.entries.first(where: { $0.aliases.at == number })?.label == "Goal")
    }

    @Test func edgeBandAndOneShortCorrection() async throws {
        let fixture = ScrollFixture()
        fixture.pages = [["A", "B", "C", "Goal"], ["B", "C", "Goal", "D"]]
        fixture.hasCover = true
        fixture.region.checkEdgeBands = true
        let result = try await fixture.run(["down", "--until", "Goal", "--in", "0,0,200,290"])
        #expect(result.scrolls == 1)
        #expect(fixture.lastDistance == 58)
        #expect(result.matches.first?.label == "Goal")
    }

    @Test func aFixedNeighbourInAFlatOutlineOnlyCountsAtTheEdge() {
        let fixture = ScrollFixture()
        fixture.hasCover = true
        fixture.region.checkEdgeBands = true
        let page = fixture.screen(["A", "B", "C", "Goal"])
        let other = fixture.screen(["X", "Y", "Z", "T"])
        let target = Outline.Entry(aliases: .init(at: 4), role: "Button", label: "Goal",
                                   frame: .init(x: 50, y: 260, width: 14, height: 15),
                                   region: .init(kind: "Bottom"), states: [])
        let edge = CGRect(x: 0, y: 0, width: 200, height: 290)
        #expect(page.region.obstruction(of: target, in: edge, outline: page.outline, previous: other.outline) != nil)
        #expect(page.region.obstruction(of: target, in: page.outline.screen.scrollRect,
                                        outline: page.outline, previous: other.outline) == nil)
    }

    @Test func persistentCoverIsNotASuccess() async throws {
        let fixture = ScrollFixture()
        fixture.pages = [["A", "B", "C", "Goal"]]
        fixture.hasCover = true
        fixture.region.checkEdgeBands = true
        do {
            _ = try await fixture.run(["down", "--until", "Goal", "--in", "0,0,200,290"])
            Issue.record("Covered row returned as a match")
        } catch let error as ScrollFailure {
            #expect(error.localizedDescription.contains("scroll_obscured"))
            #expect(error.localizedDescription.contains("(60,270)"))
            #expect(error.localizedDescription.contains("Toolbar"))
            #expect(error.hint?.contains("--in") == true)
        }
        #expect(fixture.sent == 1)
        #expect(!FileManager.default.fileExists(atPath: OutlineCache.file(for: fixture.udid, home: fixture.home).path))
    }

    @Test func fastSearchKeepsTheSameReadCount() async throws {
        let fixture = ScrollFixture()
        let result = try await fixture.run(["down", "--until", "Goal", "--timeout", "60"])
        #expect(result.scrolls == 2)
        #expect(fixture.reads == [3, 3, 3])
    }

    @Test(arguments: [false, true])
    func slowAfterFastFirstScreen(transient: Bool) async throws {
        let fixture = ScrollFixture()
        fixture.afterSwipeReadTime = transient ? 1.5 : 4.74
        if transient { fixture.transient = "In motion" }
        let result = try await fixture.run(["down", "--until", "Second", "--timeout", "12"])
        #expect(result.matches.first?.label == "Second")
        #expect(fixture.reads == [3, transient ? 3 : 2])
        #expect(fixture.sent == 1)
    }

    @Test func continuousChangesUseTheBudgetWithoutAnotherSwipe() async throws {
        let fixture = ScrollFixture()
        fixture.changing = true
        do {
            _ = try await fixture.run(["down", "--until", "Goal", "--timeout", "6"])
            Issue.record("Expected timeout")
        } catch let failure as ScrollFailure {
            #expect(failure.localizedDescription.contains("scroll_timeout"))
            #expect(failure.localizedDescription.contains("kept changing"))
            #expect(failure.localizedDescription.contains("unknown"))
            #expect(failure.hint?.contains("--timeout") == false)
        }
        #expect(fixture.time == 6)
        #expect(fixture.sent == 1)
        #expect(!FileManager.default.fileExists(atPath: OutlineCache.file(for: fixture.udid, home: fixture.home).path))
    }

    @Test func lateMatchCannotPublishOrRenewTheBudget() async throws {
        let fixture = ScrollFixture()
        fixture.afterSwipeReadTime = 1
        let old = fixture.screen(["Saved"])
        try OutlineCache.writePayload(old.payload, udid: fixture.udid, home: fixture.home)
        do {
            _ = try await fixture.run(["down", "--until", "Goal", "--timeout", "4.5"])
            Issue.record("Expected timeout")
        } catch let failure as ScrollFailure {
            #expect(failure.localizedDescription.contains("2 scrolls down"))
            #expect(failure.localizedDescription.contains("unknown"))
        }
        #expect(fixture.reads == [3, 2, 2])
        let table = try OutlineCache.read(udid: fixture.udid, home: fixture.home)
        #expect(table.entries.map(\.label) == ["Saved"])
    }

    /// On a physical device one scroll takes some seconds.
    @Test func slowScrollsNeedALongerDefaultTimeout() async throws {
        func fixture() -> ScrollFixture {
            let fixture = ScrollFixture()
            fixture.pages = (0...8).map { ["Row \($0)"] }
            fixture.readTime = 1.5
            return fixture
        }
        let late = await #expect(throws: ScrollFailure.self) { try await fixture().run(["down", "--until", "Row 6"]) }
        let message = try #require(late?.localizedDescription)
        #expect(message.hasPrefix("scroll_timeout: Reached the 15s search limit after 4 scrolls down."), "\(message)")
        #expect(try await fixture().run(["down", "--until", "Row 6"], defaultTimeout: 45).scrolls == 6)
        let missing = await #expect(throws: ScrollFailure.self) { try await fixture().run(["down", "--until", "Row 8"], defaultTimeout: 45) }
        #expect(missing?.localizedDescription.hasPrefix("scroll_limit") == true)
    }

    @Test(arguments: [[], [1, 2]])
    func lateInitialMatchCannotPublish(lists: [Int]) async throws {
        let fixture = ScrollFixture()
        fixture.lists = lists
        fixture.pages = [["First", "Second"]]
        fixture.readTime = 1
        do {
            _ = try await fixture.run(["down", "--until", "First", "--timeout", "2.25"])
            Issue.record("Expected timeout")
        } catch let failure as ScrollFailure {
            #expect(failure.localizedDescription.hasPrefix("scroll_timeout"))
            #expect(failure.localizedDescription.contains("No swipe sent"))
            #expect(!failure.localizedDescription.contains("unknown"))
        }
        #expect(fixture.sent == 0)
        #expect(!FileManager.default.fileExists(atPath: OutlineCache.file(for: fixture.udid, home: fixture.home).path))
    }

    @Test func untargetedSwipeKeepsItsShortWindow() async throws {
        let fixture = ScrollFixture()
        fixture.changing = true
        do {
            _ = try await fixture.run(["down"])
            Issue.record("Expected timeout")
        } catch let failure as ScrollFailure {
            #expect(failure.localizedDescription.contains("scroll_timeout"))
            // Without a target, the command refuses this option.
            #expect(failure.hint?.contains("--timeout") == false)
            #expect(failure.hint?.contains("sim-use swipe") == true)
        }
        #expect(fixture.time == 3)
        #expect(fixture.sent == 1)
    }

    /// The next read is often not complete for the same reason, with each area.
    @Test func incompleteScreenOffersASwipe() async throws {
        let fixture = ScrollFixture()
        fixture.isPartial = true
        await #expect { _ = try await fixture.run(["down"]) } throws: {
            let hint = ($0 as? ScrollFailure)?.hint ?? ""
            return $0.localizedDescription.hasPrefix("scroll_read:") && hint.contains("sim-use swipe") && !hint.contains("--in")
        }
        #expect(fixture.sent == 0)
    }

    @Test func slowReadsCanStillSettle() async throws {
        let fixture = ScrollFixture()
        fixture.readTime = 3.1
        let result = try await fixture.run(["down", "--until", "Second", "--timeout", "30"])
        #expect(result.scrolls == 1)
        #expect(result.matches.first?.label == "Second")
    }

    @Test func slowReadAfterSending() async throws {
        let fixture = ScrollFixture()
        fixture.readTime = 0.6
        do {
            _ = try await fixture.run(["down", "--until", "Missing", "--timeout", "1.7"])
            Issue.record("Expected timeout")
        } catch let failure as ScrollFailure {
            #expect(failure.localizedDescription.contains("scroll_timeout"))
            #expect(failure.localizedDescription.contains("0.60s"))
            #expect(failure.localizedDescription.contains("slow"))
            #expect(failure.localizedDescription.contains("unknown"))
            #expect(failure.hint?.contains("--timeout") == true)
        }
        #expect(fixture.sent == 1)
    }

    @Test func oneScrollWithoutTarget() async throws {
        let fixture = ScrollFixture()
        let result = try await fixture.run(["right"])
        #expect(result.scrolls == 1)
        #expect(result.matches.isEmpty)
        #expect(result.settle?.outcome == .changed)
    }

    @Test func noFalseNumbersWhenSavingFails() async throws {
        let fixture = ScrollFixture()
        try Data().write(to: fixture.home)
        await #expect(throws: ScrollFailure.self) { try await fixture.run(["down", "--until", "First"]) }
        #expect(fixture.sent == 0)
    }

    @Test func regionAndDirection() throws {
        let fixture = ScrollFixture()
        let left = CGRect(x: 0, y: 0, width: 200, height: 600)
        let right = left.offsetBy(dx: 200, dy: 0)
        var region = ScrollRegion()
        region.containers = [left, right]
        let page = fixture.screen(["Goal"])
        #expect(throws: ScrollFailure.self) { try region.resolve(in: page.outline, requested: nil) }
        #expect(try region.resolve(in: page.outline, requested: right) == right)
        #expect(page.entries(in: right).isEmpty)
        region.panels = [left]
        #expect(try region.resolve(in: page.outline, requested: nil) == left)
        for direction in ScrollDirection.allCases {
            let (a, b) = try ScrollRegion.stroke(in: right, direction: direction)
            #expect(right.contains(a) && right.contains(b))
            switch direction {
            case .down: #expect(a.y > b.y)
            case .up: #expect(a.y < b.y)
            case .left: #expect(a.x < b.x)
            case .right: #expect(a.x > b.x)
            }
        }
    }

    @Test(arguments: ["scroll_limit", "scroll_no_movement", "scroll_end", "scroll_timeout", "read", "app"])
    func boundedSearch(_ reason: String) async throws {
        let fixture = ScrollFixture()
        var args = ["down", "--until", "Missing"]
        switch reason {
        case "scroll_limit": args += ["--max-scrolls", "1"]
        case "scroll_no_movement": fixture.pages = [["First"]]
        case "scroll_end": fixture.pages = [["A", "B"], ["B", "C"], ["C", "D"]]
        case "scroll_timeout": args += ["--timeout", "0.1"]
        case "read": fixture.failAfterSend = true
        case "app": fixture.changeApp = true
        default: break
        }
        do {
            _ = try await fixture.run(args)
            Issue.record("Expected \(reason)")
        } catch let failure as ScrollFailure {
            let code = ["read", "app"].contains(reason) ? "scroll_unknown" : reason
            #expect(failure.localizedDescription.hasPrefix(code))
            if reason == "scroll_no_movement" { #expect(failure.localizedDescription.contains("No match.")) }
            #expect(failure.hint != nil)
        }
        #expect(fixture.sent == (reason == "scroll_timeout" ? 0 : reason == "scroll_end" ? 3 : 1))
    }
}

extension ScrollEngineTests {
    @Test(arguments: [false, true])
    func aShortListOfButtons(_ protect: Bool) async throws {
        let fixture = ScrollFixture()
        if protect { fixture.region.controlRoles = ["Button"] }
        fixture.pages = [["One", "Two"]]
        let visible = try await fixture.run(["down", "--until", "Two"])
        #expect(visible.scrolls == 0)
        let args = ["down", "--in", "10,100,100,90"]
        if protect {
            let error = await #expect(throws: ScrollFailure.self) { try await fixture.run(args) }
            #expect(error?.errorDescription?.hasPrefix("scroll_region") == true)
            #expect(fixture.sent == 0)
        } else {
            _ = try await fixture.run(args)
            #expect(fixture.sent == 1)
            #expect(fixture.lastDistance == 45)
        }
    }

    @Test func aSearchChecksEachNewStart() async throws {
        let fixture = ScrollFixture()
        fixture.region.controlRoles = ["Button"]
        fixture.pages = [["One"], ["A", "B"]]
        let error = await #expect(throws: ScrollFailure.self) {
            try await fixture.run(["down", "--until", "Missing", "--in", "10,100,100,90"])
        }
        #expect(error?.errorDescription?.hasPrefix("scroll_region") == true)
        #expect(fixture.sent == 1)
    }
}
