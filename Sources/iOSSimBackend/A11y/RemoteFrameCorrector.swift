// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Puts the elements of a remote scene at their place on the screen.
///
/// Another process can draw a part of the app's window, for example the share
/// sheet. A hit-test finds the correct element there, but the element reports
/// its frame in the space of the remote scene, so a tap on that frame misses.
/// Nothing in the reported data has the origin of the scene. The hit-test
/// shows where the scene begins and ends, and the scene's root element has the
/// same size in its own space, so the two give the offset.
///
/// The search starts only when a hit from another process does not contain
/// the probed point, and probes at the reported frame do not find the
/// element either. When the search fails, the elements lose their frames: a
/// tap must fail, not go to a wrong place.
@MainActor
final class RemoteFrameCorrector {
    typealias PointProbe = CollapsedChildrenRecovery.PointProbe

    private struct Sample {
        let point: CGPoint
        let frame: CGRect
        let hit: [String: Any]
    }

    private struct Scene {
        let offset: CGVector
        /// The root element, already at its place on the screen.
        let root: [String: Any]
    }

    private enum Placement {
        case correct
        case scene(Scene)
        /// The element moved after its hit-test, so the frames of this read are old.
        case moved
        case unknown
    }

    struct Result {
        let tree: AnyObject
        let advisory: CommandAdvisory?
        /// Some frames in `tree` are not the ones that their elements report.
        var hasMovedFrames = false
        var uncorrectedWeb: Set<Int> = []
        var webTransform: WebLinkPlacement.Transform?
        var unplaced: Set<Int> = []
    }

    static let unknownPlaceAdvisory = CommandAdvisory(
        kind: .remoteFramesUnknown,
        message: "Some elements belong to another process and their place on the screen is unknown. "
            + "They have no frame, and a tap on them fails. Run `sim-use screenshot --device <UDID> --json`. "
            + "Use image coordinates with `tap --point` only if `data.matchesUI` is true."
    )

    /// Edges are found to half a point, so sizes can differ by about one point.
    private static let tolerance: CGFloat = 2
    /// How many more elements are checked when the first does not fit.
    private static let otherElements = 5

    private let appPid: Int?
    private let app: [String: Any]?
    private let display: CGRect
    private let interface: CGRect
    private let rawProbe: PointProbe
    private var samples: [Int: [Sample]] = [:]
    private var scenes: [Int: Scene] = [:]
    private var unplaced: Set<Int> = []
    private var placedWeb: Set<Int> = []
    private var verifiedEditor: Sample?
    private var foundOffset: Set<Int> = []
    /// A page can scroll without end, so the content is read again only once.
    private var canReadAgain = true

    private init(tree: AnyObject, display: CGRect, interfaceSize: CGSize? = nil, probe: @escaping PointProbe) {
        app = (tree as? [[String: Any]])?.first
        appPid = app.flatMap(Self.pid(of:))
        self.display = display
        interface = interfaceSize.map { CGRect(origin: .zero, size: $0) } ?? display
        rawProbe = probe
    }

    /// Runs `recovery` with `probe`, and once more with corrected frames when
    /// a remote scene reported frames in its own space.
    static func recover(
        in tree: AnyObject,
        display: CGRect?,
        interfaceSize: CGSize? = nil,
        verifyWebFocus: Bool = false,
        checkWeb: Bool = true,
        probe: @escaping PointProbe,
        recovery: (AnyObject, @escaping PointProbe) async throws -> AnyObject
    ) async throws -> Result {
        guard let display else {
            let result = try await recovery(tree, probe)
            let risks = WebLinkPlacement.risks(in: result as? [[String: Any]] ?? [])
            return Result(tree: result, advisory: risks.isEmpty ? nil : WebLinkPlacement.warning, uncorrectedWeb: risks)
        }
        let corrector = RemoteFrameCorrector(tree: tree, display: display, interfaceSize: interfaceSize, probe: probe)
        var recovered = try await recovery(tree) { try await corrector.probe($0) }
        if await corrector.findScenes() == .moved {
            corrector.startAgain()
            recovered = try await recovery(tree) { try await corrector.probe($0) }
            await corrector.findScenes()
        }
        if !corrector.scenes.isEmpty {
            recovered = try await recovery(corrector.treeWithSceneRoots(tree)) { try await corrector.probe($0) }
        }
        let moved = !corrector.scenes.isEmpty
        guard let original = recovered as? [[String: Any]] else {
            return Result(tree: recovered, advisory: nil, hasMovedFrames: moved)
        }
        let web = try await WebLinkPlacement.place(
            original, display: corrector.interface, excluding: corrector.foundOffset,
            probe: checkWeb && corrector.canReadAgain ? probe : nil)
        // A web boundary or a live web check says nothing about native
        // controls that happen to share the same process.
        corrector.placedWeb = web.scaled
        let roots = web.roots
        let placed = Result(tree: roots as NSArray, advisory: web.pending.isEmpty ? nil : WebLinkPlacement.warning,
                            hasMovedFrames: moved, uncorrectedWeb: web.pending, webTransform: web.transform)
        guard !corrector.unplaced.isEmpty else { return placed }
        if verifyWebFocus {
            corrector.verifiedEditor = await corrector.verifyEditor(in: roots)
        }
        let tree = roots.map(corrector.withoutUnknownFrames) as NSArray
        guard roots.contains(where: corrector.losesUsefulFrame) else {
            return Result(tree: tree, advisory: placed.advisory, hasMovedFrames: moved,
                          uncorrectedWeb: web.pending, webTransform: web.transform, unplaced: corrector.unplaced)
        }
        return Result(tree: tree, advisory: unknownPlaceAdvisory, hasMovedFrames: true,
                      uncorrectedWeb: web.pending, unplaced: corrector.unplaced)
    }

    /// Corrects the result of one hit-test at `point`.
    static func correct(
        _ hit: [String: Any],
        at point: CGPoint,
        tree: AnyObject,
        display: CGRect?,
        probe: @escaping PointProbe
    ) async -> (hit: [String: Any], advisory: CommandAdvisory?) {
        guard let display, let pid = pid(of: hit) else { return (hit, nil) }
        let corrector = RemoteFrameCorrector(tree: tree, display: display, probe: probe)
        var hit = hit
        corrector.record(hit, at: point)
        if await corrector.findScenes() == .moved {
            corrector.startAgain()
            if let now = try? await probe(point), Self.pid(of: now) == pid {
                hit = now
                corrector.record(hit, at: point)
                await corrector.findScenes()
            } else {
                corrector.unplaced.insert(pid)
            }
        }
        if let scene = corrector.scenes[pid] { return (moved(hit, by: scene.offset), nil) }
        guard corrector.unplaced.contains(pid) else { return (hit, nil) }
        return (corrector.withoutUnknownFrames(hit), unknownPlaceAdvisory)
    }

    // MARK: - Samples

    private func probe(_ point: CGPoint) async throws -> [String: Any]? {
        guard let hit = try await rawProbe(point) else { return nil }
        record(hit, at: point)
        guard let pid = Self.pid(of: hit), let scene = scenes[pid] else { return hit }
        return Self.moved(hit, by: scene.offset)
    }

    private func record(_ hit: [String: Any], at point: CGPoint) {
        guard let pid = Self.pid(of: hit), pid != appPid,
              let frame = CollapsedChildrenRecovery.rect(of: hit), !frame.isEmpty else { return }
        samples[pid, default: []].append(Sample(point: point, frame: frame, hit: hit))
    }

    // MARK: - Scenes

    private enum Search { case done, moved }

    @discardableResult
    private func findScenes() async -> Search {
        for pid in samples.keys.sorted() {
            switch await place(pid) {
            case .correct: break
            case .scene(let scene): scenes[pid] = scene
            case .moved: return .moved
            case .unknown: unplaced.insert(pid)
            }
        }
        return .done
    }

    private func startAgain() {
        samples = [:]
        foundOffset = []
        scenes = [:]
        unplaced = []
        canReadAgain = false
    }

    private func place(_ pid: Int) async -> Placement {
        // A small element shows a small error, so it is the best one to check.
        let initial = samples[pid] ?? []
        let wrong = initial.filter { !Self.contains($0.frame, $0.point) }
        guard let start = wrong.min(by: { Self.area($0.frame) < Self.area($1.frame) }) else { return .correct }
        // An element can accept touches outside its frame.
        let first = await fit(start, of: pid)
        if first == .match { return .correct }
        if canReadAgain, await hasMoved(start) { return .moved }
        let others = await checkOthers(wrong, than: start, of: pid)
        switch others {
        case .fit: return .correct
        case .moved: return .moved
        case .doNotFit, .conflict: break
        }

        guard let found = await findOffset(of: pid, from: start.point) else {
            let fallback = await failure(of: pid, start: start)
            // Even all the centres together cannot rule out a horizontal offset.
            // Only reconsider frames that the search could not place at all.
            guard case .unknown = fallback else { return fallback }
            let check: LinkCheck
            switch first {
            case .missingEdge: check = start.frame.midY >= interface.maxY ? .clippedCentre : .edge
            case .belowDisplay: check = .clippedCorner
            default: return fallback
            }
            if check != .edge {
                guard others != .conflict, start.frame.minY < interface.maxY,
                      start.frame.minX >= interface.minX, start.frame.maxX <= interface.maxX else { return fallback }
            }
            return await checkLinks(initial, first: start, of: pid, check: check) ? .correct : fallback
        }
        let offset = found.offset
        if max(abs(offset.dx), abs(offset.dy)) <= Self.tolerance { return .correct }
        foundOffset.insert(pid)
        let isPlaced = if found.isCertain {
            await finds(start, at: Self.middle(of: start.frame.offsetBy(dx: offset.dx, dy: offset.dy)))
        } else {
            await controlsFit(offset, of: pid)
        }
        guard isPlaced else { return await failure(of: pid, start: start) }
        return .scene(Scene(offset: offset, root: Self.moved(found.root.hit, by: offset)))
    }

    private enum Others { case fit, doNotFit, conflict, moved }

    /// Whether the reported frames are right although `first` does not fill
    /// its frame. One element does not prove an error: the status bar or
    /// another element can cover it.
    private func checkOthers(_ wrong: [Sample], than first: Sample, of pid: Int) async -> Others {
        // Only at heights where the process was hit: a web page continues below the bars.
        let heights = (samples[pid] ?? []).map(\.point.y)
        guard let top = heights.min(), let bottom = heights.max() else { return .doNotFit }
        var seen: Set<String?> = [CollapsedChildrenRecovery.identityKey(for: first.hit)]
        let others = wrong.sorted { Self.area($0.frame) < Self.area($1.frame) }.filter {
            (top...bottom).contains($0.frame.midY) && seen.insert(CollapsedChildrenRecovery.identityKey(for: $0.hit)).inserted
        }.prefix(Self.otherElements)

        var fitting = 0, failing = 0
        for other in others {
            switch await fit(other, of: pid) {
            case .match: fitting += 1
            case .mismatch:
                if canReadAgain, await hasMoved(other) { return .moved }
                failing += 1
            case .missingEdge, .unavailable, .belowDisplay: continue
            }
            if max(fitting, failing) > Self.otherElements / 2 { break }
        }
        // WebKit finds the nearest element, so one can fit a wrong frame by chance.
        if fitting >= 2 && fitting > failing { return .fit }
        return failing > 0 ? .conflict : .doNotFit
    }

    /// Whether the same point still finds the element, but with another frame.
    private func hasMoved(_ sample: Sample) async -> Bool {
        guard let hit = try? await rawProbe(sample.point), let frame = CollapsedChildrenRecovery.rect(of: hit) else { return false }
        return Self.pid(of: hit) == Self.pid(of: sample.hit) && hit["role"] as? String == sample.hit["role"] as? String
            && hit["AXLabel"] as? String == sample.hit["AXLabel"] as? String && frame != sample.frame
    }

    private enum Fit { case match, mismatch, unavailable, missingEdge, belowDisplay }

    private func fit(_ sample: Sample, of pid: Int) async -> Fit {
        let corners = Self.corners(of: sample.frame)
        for point in corners {
            guard let hit = try? await rawProbe(point) else {
                let distance = min(abs(point.x - display.minX), abs(display.maxX - point.x))
                if let frame = edgeLink(sample.hit, of: pid), distance < abs(frame.midX - point.x) { return .missingEdge }
                // Only the second corner can be outside if the first one matched on the display.
                guard point.y >= interface.maxY, interface.contains(corners[0]),
                      sample.hit["role"] as? String == "AXLink", WebControlRecovery.isWebContent(sample.hit) else { return .unavailable }
                return .belowDisplay
            }
            guard Self.pid(of: hit) == pid else { return .unavailable }
            guard CollapsedChildrenRecovery.identityKey(for: hit) == CollapsedChildrenRecovery.identityKey(for: sample.hit) else { return .mismatch }
        }
        return .match
    }

    // Even with a small page margin, the outer corner can be closer to the
    // display edge than to the centre of the link. Do not assume a fixed inset.
    private func edgeLink(_ node: [String: Any], of pid: Int) -> CGRect? {
        guard Self.pid(of: node) == pid, node["role"] as? String == "AXLink", WebControlRecovery.isWebContent(node),
              let frame = CollapsedChildrenRecovery.rect(of: node), !frame.isEmpty,
              min(abs(frame.minX - display.minX), abs(display.maxX - frame.maxX)) < frame.width / 2 else { return nil }
        return frame
    }

    private enum LinkCheck { case edge, clippedCentre, clippedCorner }

    // A non-link found during the search can be a scene root. Exclude mixed
    // scenes, but only use the original grid and flat tree as candidates.
    private func checkLinks(_ initial: [Sample], first: Sample, of pid: Int, check: LinkCheck) async -> Bool {
        let flat = (app?["children"] as? [[String: Any]] ?? []).filter { Self.pid(of: $0) == pid }
        guard (samples[pid] ?? []).allSatisfy({ $0.hit["role"] as? String == "AXLink" }),
              flat.allSatisfy({ $0["role"] as? String == "AXLink" }),
              let firstKey = CollapsedChildrenRecovery.identityKey(for: first.hit) else { return false }

        // Never replace a failed check on the screen. A different row at
        // the lower corner can reveal an offset that all centres hide.
        var seen = Set([firstKey])
        let centre = Self.middle(of: first.frame)
        if check == .edge || (check == .clippedCorner && interface.contains(centre)) {
            guard await matchesLink(first.hit, key: firstKey, of: pid, at: centre) else { return false }
        }
        // A clipped corner still requires three complete links, even if its centre matched.
        var count = check == .edge ? 1 : 0

        // The narrowest links are most sensitive to a horizontal offset.
        let bounds = check == .edge ? display : interface
        let links = (flat + initial.map(\.hit)).compactMap { node -> ([String: Any], CGRect)? in
            guard let frame = check == .clippedCorner ? CollapsedChildrenRecovery.rect(of: node) : edgeLink(node, of: pid),
                  !frame.isEmpty, bounds.contains(frame), WebControlRecovery.isWebContent(node) else { return nil }
            return (node, frame)
        }
        for (node, frame) in links.sorted(by: { $0.1.width < $1.1.width }) {
            guard let key = CollapsedChildrenRecovery.identityKey(for: node), seen.insert(key).inserted else { continue }
            let middle = Self.middle(of: frame)
            let points: [CGPoint]
            if check == .clippedCorner {
                points = Self.corners(of: frame) + [middle]
            } else if count == 0 {
                // A wider centre can hide an offset that the original link would expose.
                guard frame.width <= first.frame.width else { return false }
                points = [middle]
            } else {
                points = [middle] + Self.corners(of: frame).map { CGPoint(x: frame.midX, y: $0.y) }
            }
            for point in points {
                guard await matchesLink(node, key: key, of: pid, at: point) else { return false }
            }
            count += 1
            if count == (check == .clippedCorner ? 3 : Self.otherElements) { break }
        }
        return count >= 3
    }

    private func matchesLink(_ node: [String: Any], key: String, of pid: Int, at point: CGPoint) async -> Bool {
        guard let hit = try? await rawProbe(point), Self.pid(of: hit) == pid, WebControlRecovery.isWebContent(hit) else { return false }
        return (hit["AXUniqueId"] as? String) == (node["AXUniqueId"] as? String)
            && CollapsedChildrenRecovery.identityKey(for: hit) == key
    }

    /// The elements of a process without its root. The root contains most
    /// points, also in its own space, so it does not show a wrong frame.
    private func controls(of pid: Int) -> [Sample] {
        let all = samples[pid] ?? []
        let largest = all.map { Self.area($0.frame) }.max() ?? 0
        return all.filter { Self.area($0.frame) < largest }
    }

    /// No offset was found. The frames stay when they are good enough for a tap.
    private func failure(of pid: Int, start: Sample) async -> Placement {
        let controls = controls(of: pid)
        if controls.isEmpty {
            return await finds(start, at: Self.middle(of: start.frame)) ? .correct : .unknown
        }
        let matches = controls.count { Self.contains($0.frame, $0.point) }
        return matches * 2 < controls.count ? .unknown : .correct
    }

    /// Whether each control that is fully on the screen fills its moved frame.
    /// The size of the scene did not confirm this offset, so a part of the
    /// scene can be covered and the offset can be wrong by that part.
    private func controlsFit(_ offset: CGVector, of pid: Int) async -> Bool {
        var checked: Set<String> = []
        for sample in controls(of: pid) {
            let frame = sample.frame.offsetBy(dx: offset.dx, dy: offset.dy)
            guard display.contains(frame), let key = CollapsedChildrenRecovery.identityKey(for: sample.hit),
                  checked.insert(key).inserted else { continue }
            guard await fills(sample, frame) else { return false }
        }
        return !checked.isEmpty
    }

    /// Whether hit-tests at two opposite corners of `frame` find the element.
    /// They show a wrong place in each direction, also for a large element.
    private func fills(_ sample: Sample, _ frame: CGRect) async -> Bool {
        for point in Self.corners(of: frame) {
            guard await finds(sample, at: point) else { return false }
        }
        return true
    }

    private static func corners(of frame: CGRect) -> [CGPoint] {
        let inner = frame.insetBy(dx: min(tolerance, frame.width / 4), dy: min(tolerance, frame.height / 4))
        return [CGPoint(x: inner.minX, y: inner.minY), CGPoint(x: inner.maxX, y: inner.maxY)]
    }

    private func finds(_ sample: Sample, at point: CGPoint) async -> Bool {
        guard let hit = try? await rawProbe(point) else { return false }
        return CollapsedChildrenRecovery.identityKey(for: hit) == CollapsedChildrenRecovery.identityKey(for: sample.hit)
    }

    private func findOffset(of pid: Int, from start: CGPoint) async -> (root: Sample, offset: CGVector, isCertain: Bool)? {
        let limits = display.insetBy(dx: 1, dy: 1)
        let left = await edge(of: pid, from: start.x, to: limits.minX) { CGPoint(x: $0, y: start.y) }
        let right = await edge(of: pid, from: start.x, to: limits.maxX) { CGPoint(x: $0, y: start.y) }
        let top = await edge(of: pid, from: start.y, to: limits.minY) { CGPoint(x: start.x, y: $0) }
        let bottom = await edge(of: pid, from: start.y, to: limits.maxY) { CGPoint(x: start.x, y: $0) }

        func sizeDifference(_ sample: Sample) -> CGFloat {
            abs(sample.frame.width - (right - left)) + abs(sample.frame.height - (bottom - top))
        }
        guard let root = (samples[pid] ?? []).min(by: { sizeDifference($0) < sizeDifference($1) }),
              let dx = await horizontalOffset(
                  of: pid, bounds: CGRect(x: left, y: top, width: right - left, height: bottom - top),
                  limits: limits, root: root.frame),
              let dy = await offset(
                  of: pid, edges: (top, bottom), limits: (limits.minY, limits.maxY), own: (root.frame.minY, root.frame.maxY),
                  across: (left, right), point: { CGPoint(x: $1, y: $0) }) else { return nil }
        return (root, CGVector(dx: dx.value, dy: dy.value), dx.isCertain && dy.isCertain)
    }

    private func horizontalOffset(
        of pid: Int, bounds: CGRect, limits: CGRect, root: CGRect
    ) async -> (value: CGFloat, isCertain: Bool)? {
        if let dx = await offset(
            of: pid, edges: (bounds.minX, bounds.maxX), limits: (limits.minX, limits.maxX),
            own: (root.minX, root.maxX), across: (bounds.minY, bounds.maxY),
            point: { CGPoint(x: $0, y: $1) }) {
            return dx
        }

        // The first line can cross both rounded corners of a share sheet.
        // Try one line through the middle. A wider line alone cannot rule out a cover.
        guard root.width - bounds.width > Self.tolerance else { return nil }

        // Extra edge probes must not change the vote in failure(of:start:).
        let original = samples
        defer { samples = original }
        guard await isHit(pid, at: Self.middle(of: bounds)) else { return nil }
        let left = await edge(of: pid, from: bounds.midX, to: limits.minX) { CGPoint(x: $0, y: bounds.midY) }
        let right = await edge(of: pid, from: bounds.midX, to: limits.maxX) { CGPoint(x: $0, y: bounds.midY) }
        guard left <= bounds.minX + Self.tolerance, right >= bounds.maxX - Self.tolerance,
              abs(right - left - root.width) <= Self.tolerance else { return nil }
        return ((left - root.minX).rounded(), true)
    }

    /// The last coordinate between `inside` and `limit` that hits the process.
    private func edge(of pid: Int, from inside: CGFloat, to limit: CGFloat, point: (CGFloat) -> CGPoint) async -> CGFloat {
        if await isHit(pid, at: point(limit)) { return limit }
        var inside = inside
        var outside = limit
        while abs(inside - outside) > 0.5 {
            let middle = (inside + outside) / 2
            if await isHit(pid, at: point(middle)) { inside = middle } else { outside = middle }
        }
        return (inside + outside) / 2
    }

    private func isHit(_ pid: Int, at point: CGPoint) async -> Bool {
        guard let hit = try? await rawProbe(point) else { return false }
        record(hit, at: point)
        return Self.pid(of: hit) == pid
    }

    /// The offset along one axis, or nil when the edges do not show it. It is
    /// certain when both edges agree.
    private func offset(
        of pid: Int,
        edges: (low: CGFloat, high: CGFloat),
        limits: (low: CGFloat, high: CGFloat),
        own: (low: CGFloat, high: CGFloat),
        across: (low: CGFloat, high: CGFloat),
        point: (CGFloat, CGFloat) -> CGPoint
    ) async -> (value: CGFloat, isCertain: Bool)? {
        let fromLow = (edges.low - own.low).rounded()
        let fromHigh = (edges.high - own.high).rounded()
        let missing = (own.high - own.low) - (edges.high - edges.low)
        if abs(missing) <= Self.tolerance { return (fromLow, true) }
        guard missing > 0 else { return nil }

        // The scene continues outside the display on one side.
        switch (edges.low == limits.low, edges.high == limits.high) {
        case (true, false): return (fromHigh, false)
        case (false, true): return (fromLow, false)
        case (true, true): return nil
        case (false, false): break
        }

        // The scene of a popover includes the band of its arrow, but only the
        // arrow itself is hit there. The other edge is the correct one.
        for (line, offset) in [(edges.low - 4, fromHigh), (edges.high + 4, fromLow)] {
            for position in stride(from: across.low, through: across.high, by: 10)
            where await isHit(pid, at: point(line, position)) {
                return (offset, false)
            }
        }
        return nil
    }

    /// Adds the root of each scene as a container. As a hit it would cover
    /// the controls inside it, and the recovery would not look for them.
    private func treeWithSceneRoots(_ tree: AnyObject) -> AnyObject {
        guard var roots = tree as? [[String: Any]], var app = roots.first else { return tree }
        let containers = scenes.sorted { $0.key < $1.key }.map { scene in
            var root = scene.value.root
            root["children"] = [[String: Any]]()
            return root
        }
        app["children"] = containers + (app["children"] as? [[String: Any]] ?? [])
        roots[0] = app
        return roots as NSArray
    }

    // MARK: - Paste

    /// A hit outside a field can return the nearest editor. Use the frame of
    /// the hit from this read, not the probed point or a pre-keyboard frame.
    private func verifyEditor(in roots: [[String: Any]]) async -> Sample? {
        var stack = roots
        var editor: [String: Any]?
        while let node = stack.popLast() {
            stack += node["children"] as? [[String: Any]] ?? []
            guard Self.isWebEditor(node) else { continue }
            guard editor == nil else { return nil }
            editor = node
        }
        guard let editor, let pid = Self.pid(of: editor), unplaced.contains(pid),
              let sample = samples[pid]?.first(where: { Self.matchesEditor(editor, $0.hit) }),
              display.contains(sample.frame) else { return nil }

        let frame = sample.frame
        let inner = frame.insetBy(dx: min(4, frame.width / 4), dy: min(4, frame.height / 4))
        let points = [CGPoint(x: inner.minX, y: inner.minY), CGPoint(x: inner.maxX, y: inner.maxY), Self.middle(of: frame)]
        for point in points {
            guard let hit = try? await rawProbe(point), Self.matchesEditor(editor, hit) else { return nil }
        }
        SimUseLogger().debug().log("Verified web editor from probe \(sample.point) at \(frame)")
        return sample
    }

    private static func isWebEditor(_ node: [String: Any]) -> Bool {
        guard let traits = node["traits"] as? [String] else { return false }
        return traits.contains("WebContent") && traits.contains("TextEntry") && traits.contains("IsEditing")
    }

    private static func matchesEditor(_ editor: [String: Any], _ hit: [String: Any]) -> Bool {
        guard let key = CollapsedChildrenRecovery.identityKey(for: editor) else { return false }
        return isWebEditor(hit) && pid(of: editor) == pid(of: hit)
            && key == CollapsedChildrenRecovery.identityKey(for: hit)
            && CollapsedChildrenRecovery.rect(of: editor) == CollapsedChildrenRecovery.rect(of: hit)
            && (editor["AXUniqueId"] as? String) == (hit["AXUniqueId"] as? String)
            && (editor["AXValue"] as? String) == (hit["AXValue"] as? String)
    }

    // MARK: - Nodes

    private static func pid(of node: [String: Any]) -> Int? {
        (node["pid"] as? NSNumber)?.intValue
    }

    private static func middle(of frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    private static func area(_ frame: CGRect) -> CGFloat {
        frame.width * frame.height
    }

    private func isUnplaced(_ node: [String: Any]) -> Bool {
        guard let pid = Self.pid(of: node), unplaced.contains(pid) else { return false }
        if placedWeb.contains(pid), WebControlRecovery.isWebContent(node) { return false }
        return verifiedEditor.map { Self.matchesEditor($0.hit, node) } != true
    }

    /// Whether `withoutUnknownFrames` takes away more than small icons without a name, such as
    /// those of the status bar. Nobody looks for them, so their loss needs no note.
    private func losesUsefulFrame(_ node: [String: Any]) -> Bool {
        if isUnplaced(node), !Self.isUnnamedIcon(node) { return true }
        return (node["children"] as? [[String: Any]] ?? []).contains(where: losesUsefulFrame)
    }

    private static func isUnnamedIcon(_ node: [String: Any]) -> Bool {
        guard node["role"] as? String == "AXGenericElement", let frame = CollapsedChildrenRecovery.rect(of: node),
              max(frame.width, frame.height) < 44 else { return false }
        // A value can be a number.
        return ["AXLabel", "AXValue"].allSatisfy { node[$0] == nil || node[$0] is NSNull || node[$0] as? String == "" }
    }

    private func withoutUnknownFrames(_ node: [String: Any]) -> [String: Any] {
        var node = node
        if isUnplaced(node) {
            node["AXFrame"] = nil
            node["frame"] = nil
        }
        if let children = node["children"] as? [[String: Any]] {
            node["children"] = children.map(withoutUnknownFrames)
        }
        return node
    }

    private static func contains(_ frame: CGRect, _ point: CGPoint) -> Bool {
        frame.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    }

    static func moved(_ node: [String: Any], by offset: CGVector) -> [String: Any] {
        var node = node
        if let frame = CollapsedChildrenRecovery.rect(of: node)?.offsetBy(dx: offset.dx, dy: offset.dy) {
            node["AXFrame"] = NSStringFromRect(frame)
            node["frame"] = ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
        }
        // The activation point is in the same space as the frame. One that stayed behind could
        // be inside the moved frame by chance and send the touch to the wrong place.
        // (0, 0) means that the element has no point, and must not become a real one by the move.
        if let point = node["activation_point"] as? [String: Any],
           let x = (point["x"] as? NSNumber)?.doubleValue, let y = (point["y"] as? NSNumber)?.doubleValue {
            node["activation_point"] = x == 0 && y == 0 ? nil : ["x": x + offset.dx, "y": y + offset.dy]
        }
        if let children = node["children"] as? [[String: Any]] {
            node["children"] = children.map { moved($0, by: offset) }
        }
        return node
    }
}
