// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct ScrollFailure: LocalizedError, HintProviding {
    let errorDescription: String?
    let hint: String?

    init(_ message: String, _ hint: String) {
        errorDescription = message
        self.hint = hint
    }
}

/// A failed swipe, with the code of its cause.
struct ScrollInputFailure: LocalizedError, HintProviding, CodeProviding {
    let errorDescription: String?
    let hint: String?
    let code: String
}

/// `swipe` throws this when the device got nothing of the swipe.
package struct ScrollNotSent: Error {
    let cause: any LocalizedError & HintProviding & CodeProviding

    package init(_ cause: any LocalizedError & HintProviding & CodeProviding) { self.cause = cause }
}

public struct ScrollResult: Codable, CommandAdvisoryProviding {
    private enum CodingKeys: String, CodingKey { case scrolls, matches, settle }

    struct Match: Codable {
        let aliases: Outline.Aliases
        let role: String
        let label: String
        let frame: Outline.Frame
        /// True for an element above or below the rows on the first screen. A row that is not visible can have the same label.
        var outsideList: Bool?
    }

    let scrolls: Int
    let matches: [Match]
    let settle: ActionObservation?
    /// Not a part of `data`: see `CommandAdvisoryProviding`.
    public package(set) var commandAdvisory: CommandAdvisory?

    package func output(for options: ScrollOptions) -> CommandOutput {
        let lines = matches.map {
            "Found @\($0.aliases.at) \($0.role) \($0.label.debugDescription) "
                + ($0.outsideList == true ? "outside the list " : "") + "after \(scrolls) "
                + "\(scrolls == 1 ? "scroll" : "scrolls") \(options.direction.rawValue)."
        }
        return CommandOutput.lines(lines).adding(settle)
    }
}

/// Only the fetch may skip deep elements during motion. A settled screen
/// and its alias table must still satisfy the caller's original mode.
package struct ScrollRead {
    package let mode: DeepReadMode
    let wanted: DeepReadMode

    package func screen(
        outline: Outline, udid: String, region: ScrollRegion, orientation: String?,
        appPackage: String?, processID: Int?, report: DeepReadReport?, isComplete: Bool = true
    ) -> ScrollScreen {
        let payload = OutlineCache.makePayload(
            outline: outline, udid: udid, orientation: orientation, appPackage: appPackage,
            processID: processID, deepRead: wanted)
        return ScrollScreen(outline: outline, payload: payload, region: region,
                            partial: !isComplete || report?.isPartial(for: wanted) == true)
    }
}

package struct ScrollScreen {
    let outline: Outline
    let payload: OutlineCache.Payload
    let region: ScrollRegion
    let snapshot: WaitSnapshot

    package init(outline: Outline, payload: OutlineCache.Payload, region: ScrollRegion, partial: Bool = false) {
        self.outline = outline
        self.payload = payload
        self.region = region
        snapshot = WaitSnapshot(appLabel: outline.appLabel, entries: outline.entries,
                                comparesDeepElements: false, isPartial: partial)
    }

    func entries(in area: CGRect) -> [Outline.Entry] {
        outline.entries.filter {
            let frame = $0.frame.scrollRect
            return $0.frame.width > 0 && $0.frame.height > 0
                && area.contains(CGPoint(x: frame.midX, y: frame.midY)) && area.contains(ScrollRegion.point($0))
        }
    }

    /// What can match when the area comes from the rows of a list: the elements in it, and those above or below
    /// the rows in the same column, such as a title or a link in a footer. A bar can match only between two rows.
    /// An element in `seen` did not move with the last swipe, so it does not scroll.
    func entriesOfPage(in area: CGRect, seen: [Outline.Entry]) throws -> (inside: [Outline.Entry], around: [Outline.Entry]) {
        let bars = ["NavBar", "Toolbar", "TabBar", "SearchBar", "StatusBar", "Leading", "Trailing", "RadioButton", "Tab"]
        let rows = region.rows(in: outline)
        func centre(_ entry: Outline.Entry) -> CGPoint {
            let frame = entry.frame.scrollRect
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        func scrolls(_ entry: Outline.Entry) -> Bool {
            !seen.contains {
                $0.frame == entry.frame && $0.role == entry.role && $0.label == entry.label && $0.value == entry.value
                    && $0.uniqueId == entry.uniqueId && $0.resourceId == entry.resourceId
            }
        }
        func isBar(_ entry: Outline.Entry) -> Bool {
            entry.aliases.list == nil && (bars.contains(entry.region.kind) || bars.contains(entry.role))
        }
        let inside = entries(in: area).filter { entry in
            // A row that is cut off keeps its full frame, which can cover a bar.
            scrolls(entry) && !(isBar(entry) && rows.contains { $0.contains(centre(entry)) })
        }
        let around = entries(in: try region.front(in: outline)).filter { entry in
            let centre = centre(entry)
            return (area.minX...area.maxX).contains(centre.x) && !(area.minY...area.maxY).contains(centre.y)
                && scrolls(entry) && !isBar(entry)
        }
        return (inside, around)
    }

    func progress(in area: CGRect) -> WaitSnapshot.Signature {
        let content = entries(in: area).filter { $0.region.kind != "Top" && $0.role != "StatusBar" }
        return WaitSnapshot(appLabel: outline.appLabel, entries: content).signature
    }

    /// A changed label alone does not establish that a list moved.
    /// Look for a shared, unambiguous row that moved with the finger.
    func advanced(from before: ScrollScreen, in area: CGRect, direction: ScrollDirection) -> Bool {
        func positions(_ screen: ScrollScreen) -> [String: [Outline.Entry]] {
            Dictionary(grouping: screen.entries(in: area)) { $0.uniqueId ?? $0.resourceId ?? $0.label }
        }
        let old = positions(before)
        return positions(self).contains { key, rows in
            guard !key.isEmpty, rows.count == 1, let prior = old[key], prior.count == 1 else { return false }
            let a = prior[0].frame.scrollRect
            let b = rows[0].frame.scrollRect
            switch direction {
            case .down: return b.midY < a.midY
            case .up: return b.midY > a.midY
            case .right: return b.midX < a.midX
            case .left: return b.midX > a.midX
            }
        }
    }

    func publish(
        matches: [Outline.Entry], outsideList: Bool = false, count: Int, baseline: ActionSettle.Baseline, first: ScrollScreen,
        seconds: Double, reads: Int, quiet: Double, home: URL
    ) throws -> ScrollResult {
        let result = ActionSettle.compare(
            snapshot, baseline: baseline.items ?? first.outline.entries.map(OutlineDiff.Item.init),
            highest: baseline.items == nil ? nil : baseline.highest, settled: true,
            seconds: seconds, reads: reads, settings: .init(quiet: quiet))
        let (observation, numbers) = ActionSettle.publish(
            result, baseline: baseline, payload: payload, screen: outline.text, udid: payload.udid, home: home)
        let found = try matches.map { entry in
            guard let number = numbers?[entry.aliases.at] else {
                throw ScrollFailure("scroll_alias: Found a match but could not save its number.",
                                    "Run sim-use ui before using a number.")
            }
            return ScrollResult.Match(aliases: .init(at: number, list: entry.aliases.list), role: entry.role,
                                      label: entry.label, frame: entry.frame, outsideList: outsideList ? true : nil)
        }
        return ScrollResult(scrolls: count, matches: found, settle: count == 0 ? nil : observation)
    }
}

package enum ScrollEngine {
    private static func limitMessage(_ budget: Double, _ distance: String) -> String {
        "scroll_timeout: Reached the \(String(format: "%gs", budget)) search limit after \(distance)."
    }

    /// The time ended before `run` could start.
    package static func timeoutBeforeStart(_ options: ScrollOptions, budget: Double) -> any Error {
        ScrollFailure(
            limitMessage(budget, "0 scrolls \(options.direction.rawValue)") + " No swipe sent.",
            "Check sim-use ui before retrying. Allow more time with --timeout.")
    }

    /// `defaultTimeout` has the seconds for a command without `--timeout`.
    /// `fetch` can throw `ActionSettle.TimeIsOver` when a read does not end before the time limit.
    /// `start` is the time of `now` when the command started, if it had to do something before this.
    package static func run(
        _ options: ScrollOptions, udid: String, quiet: TimeInterval,
        home: URL = OutlineCache.homeDirectory, defaultTimeout: Double = 15, start: TimeInterval? = nil,
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleep: (TimeInterval) async throws -> Void = { try await HostWait.poll(for: .seconds($0)) },
        fetch: (ScrollRead) async throws -> ScrollScreen,
        swipe: (CGPoint, CGPoint) async throws -> Void
    ) async throws -> ScrollResult {
        let start = start ?? now()
        let budget = options.timeout ?? defaultTimeout
        let deadline = start + budget
        let published = ActionSettle.Baseline.read(udid: udid, home: home)
        let mode = published.deepRead ?? .auto
        let selector = options.selector
        let requested = try options.rectangle
        let limit = options.maxScrolls ?? 6
        let direction = options.direction.rawValue
        var count = 0
        var reads = 0
        var lastRead = 0.0
        var observingSince = start
        var lastSignature: WaitSnapshot.Signature?
        var consecutiveChanges = 0
        let advice = "Run sim-use ui before scrolling again. Limit the content area with --in x,y,width,height."
        let otherWay = "use sim-use swipe and check the result with sim-use screenshot."
        var distance: String { "\(count) \(count == 1 ? "scroll" : "scrolls") \(direction)" }
        func unknown(_ reason: String) -> ScrollFailure {
            ScrollFailure("scroll_unknown: Scroll \(count) may have been sent. \(reason) Result unknown.", advice)
        }
        func timeout(unsettled: Bool = false) -> ScrollFailure {
            let duration = String(format: "%.2fs", lastRead)
            let state = unsettled ? " The last swipe's result is unknown." : ""
            if selector.isEmpty {
                return ScrollFailure(
                    "scroll_timeout: Time limit after \(distance). Last screen read took \(duration).\(state)",
                    "Check sim-use ui before retrying. If the reads are slow, \(otherWay)")
            }
            var message = limitMessage(budget, distance)
            message += count == 0 ? " No swipe sent." : state
            if lastSignature != nil { message += " Last screen read took \(duration)." }
            let check = "Check sim-use ui before retrying."
            if consecutiveChanges >= 2 {
                return ScrollFailure(message + " The screen kept changing.",
                                     "\(check) Wait for the screen to settle. A longer timeout cannot stop continuous changes.")
            }
            if lastSignature != nil, lastRead > 0, lastRead * 2 >= now() - observingSince {
                message += " A slow read used at least half the observation time."
            }
            return ScrollFailure(message, "\(check) Allow more time with --timeout.")
        }

        // Private reads must never replace the table an agent still uses.
        var latest: ScrollScreen?
        func read(_ complete: Bool) async throws -> WaitSnapshot {
            try Task.checkCancellation()
            guard now() < deadline else { throw timeout() }
            let readStart = now()
            defer { lastRead = now() - readStart }
            let next: ScrollScreen
            do {
                next = try await fetch(ScrollRead(mode: complete ? mode : .off, wanted: mode))
            } catch is ActionSettle.TimeIsOver where count == 0 {
                throw timeout()
            }
            if let previous = latest {
                guard previous.payload.appPackage == next.payload.appPackage,
                      previous.payload.processID == next.payload.processID,
                      previous.payload.orientation == next.payload.orientation,
                      previous.outline.screen == next.outline.screen else {
                    throw ScrollFailure("The foreground app or display changed.", advice)
                }
            }
            if !selector.isEmpty {
                let signature = next.snapshot.signature
                if let lastSignature {
                    consecutiveChanges = signature == lastSignature ? 0 : consecutiveChanges + 1
                }
                lastSignature = signature
            }
            reads += 1
            latest = next
            return next.snapshot
        }

        if selector.isEmpty {
            _ = try await read(true)
        } else {
            let initial = WaitRequest(selector: nil, absent: false, stable: true, quiet: quiet,
                                      timeout: budget, pollInterval: 0.25)
            guard case .met = try await WaitEngine.observe(initial, now: now, sleep: sleep, fetch: { try await read(true) }) else {
                if now() >= deadline { throw timeout() }
                throw ScrollFailure("scroll_unstable: The initial screen did not settle. No scroll sent.", advice)
            }
        }
        guard let first = latest, !first.snapshot.isPartial else {
            throw ScrollFailure("scroll_read: Incomplete initial screen. No scroll sent.",
                                "The next read can also be incomplete. If it is, \(otherWay)")
        }
        let choice = Result { try first.region.choose(in: first.outline, direction: options.direction, requested: requested) }
        // Only a swipe needs one clear area. A target that is already visible does not.
        if (try? choice.get())?.isColumn != false, requested == nil, !selector.isEmpty,
           let front = try? first.region.front(in: first.outline) {
            let matches = try selector.matches(in: first.entries(in: front))
            if !matches.isEmpty, matches.allSatisfy({
                first.region.obstruction(of: $0, in: front, outline: first.outline, previous: nil) == nil
            }) {
                guard now() < deadline else { throw timeout() }
                return try first.publish(matches: matches, count: 0, baseline: published, first: first,
                                         seconds: now() - start, reads: reads, quiet: quiet, home: home)
            }
        }
        var (area, isColumn) = try choice.get()
        let fixed = requested ?? (isColumn ? area : nil)
        var advanced = false
        var correction: ScrollFailure?
        var previous: ScrollScreen?
        var hasRows = false
        let seen = (try? first.region.front(in: first.outline)).map(first.entries(in:)) ?? []
        while let current = latest {
            guard now() < deadline else { throw timeout() }
            let rows = fixed == nil ? current.region.joinedRows(in: current.outline) : []
            var shown = current.entries(in: area)
            // The end of a page can show no list.
            hasRows = hasRows || (fixed == nil && !current.region.rows(in: current.outline).isEmpty)
            if hasRows, !selector.isEmpty {
                let page = try current.entriesOfPage(in: area, seen: count == 0 ? [] : seen)
                shown = count == 0 ? page.inside : page.inside + page.around
                if count == 0, try selector.matches(in: page.inside).isEmpty {
                    // Do not swipe for a target that is visible. On a page that does not scroll, a short swipe can tap a row.
                    let outside = try selector.matches(in: page.around)
                    if !outside.isEmpty {
                        return try current.publish(matches: outside, outsideList: true, count: 0, baseline: published, first: first,
                                                   seconds: now() - start, reads: reads, quiet: quiet, home: home)
                    }
                }
            }
            let matches = selector.isEmpty ? [] : try selector.matches(in: shown)
            if let correction, matches.isEmpty { throw correction }
            // Before a swipe, an edge of joined lists is only the place of a row, not of a view.
            let edges = count == 0 && !rows.isEmpty ? try current.region.front(in: current.outline) : area
            let blocked = matches.lazy.compactMap {
                current.region.obstruction(of: $0, in: edges, outline: current.outline, previous: previous?.outline)
            }.first
            if let blocked {
                let point = ScrollRegion.point(matches[0])
                let (start, end) = try ScrollRegion.stroke(in: area, direction: options.direction)
                let inward = (start.x - end.x) * (point.x - area.midX) + (start.y - end.y) * (point.y - area.midY)
                guard correction == nil, count < limit, matches.count == 1, inward > 0 else { throw blocked }
            }
            if (!matches.isEmpty && blocked == nil) || (selector.isEmpty && count == 1) {
                return try current.publish(matches: matches, count: count, baseline: published, first: first,
                                           seconds: now() - start, reads: reads, quiet: quiet, home: home)
            }
            if let previous, blocked == nil {
                if previous.progress(in: area) == current.progress(in: area) {
                    if advanced {
                        throw ScrollFailure("scroll_end: Reached the end of the list after \(distance). No match.",
                                            "Check the target or scroll in the opposite direction.")
                    }
                    throw ScrollFailure("scroll_no_movement: No match. No visible movement on scroll \(count) \(direction).",
                                        "Check the direction or select a list with --in x,y,width,height.")
                }
                advanced = advanced || current.advanced(from: previous, in: area, direction: options.direction)
            }
            guard count < limit else {
                throw ScrollFailure("scroll_limit: No match after \(distance).",
                                    "Check the direction or raise --max-scrolls.")
            }
            guard now() < deadline else { throw timeout() }
            try Task.checkCancellation()
            correction = blocked
            let (from, to) = try current.region.plannedStroke(
                in: area, direction: options.direction, rows: rows, outline: current.outline, correction: blocked)
            previous = current
            count += 1
            do {
                try await swipe(from, to)
            } catch let refusal as ScrollNotSent {
                count -= 1
                guard count > 0 else { throw refusal.cause }
                throw ScrollInputFailure(
                    errorDescription: "scroll_refused: \(distance) sent. The next one was not sent: \(refusal.cause.localizedDescription)",
                    // The hint of the cause can say to run the command again, which would scroll too far.
                    hint: "Do not repeat this command: the screen moved already. When the device takes input again, run sim-use ui and scroll on from there.",
                    code: refusal.cause.code)
            } catch {
                let failure = unknown(error.localizedDescription)
                guard let code = (error as? CodeProviding)?.code else { throw failure }
                throw ScrollInputFailure(errorDescription: failure.errorDescription, hint: failure.hint, code: code)
            }
            observingSince = now()
            lastSignature = nil
            consecutiveChanges = 0
            let remaining = deadline - observingSince
            guard remaining > 0 else { throw timeout(unsettled: true) }
            // A stationary screen cannot predict the cost or number of reads
            // after a swipe. Only an untargeted swipe has its own time limit.
            let watch = selector.isEmpty ? min(remaining, max(3, lastRead * 2 + quiet)) : remaining
            let settings = ActionSettle.Settings(quiet: quiet, timeout: watch, idle: min(1, remaining))
            let step = await ActionSettle.observe(
                baseline: current.outline.entries.map(OutlineDiff.Item.init),
                settings: settings, now: now, sleep: sleep, fetch: read)
            guard now() < deadline else { throw timeout(unsettled: true) }
            guard step.settled != nil, let next = latest else {
                if let error = step.observation.readError { throw unknown(error) }
                if step.observation.outcome == .notSettled { throw timeout(unsettled: true) }
                throw unknown("The screen did not settle.")
            }
            guard next.region.panels == first.region.panels,
                  let nextArea = try? next.region.resolve(in: next.outline, requested: fixed),
                  nextArea.intersects(area) else {
                throw unknown("The scroll area changed.")
            }
            area = nextArea
        }
        throw ScrollFailure("scroll_read: Missing screen.", advice)
    }
}
