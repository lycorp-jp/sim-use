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
        case unknown
    }

    struct Result {
        let tree: AnyObject
        let advisory: CommandAdvisory?
    }

    static let unknownPlaceAdvisory = CommandAdvisory(
        kind: .remoteFramesUnknown,
        message: "Some elements belong to another process and their place on the screen is unknown. They have no frame, and a tap on them fails. Take a screenshot and tap with coordinates."
    )

    /// Edges are found to half a point, so sizes can differ by about one point.
    private static let tolerance: CGFloat = 2

    private let appPid: Int?
    private let display: CGRect
    private let rawProbe: PointProbe
    private var samples: [Int: [Sample]] = [:]
    private var scenes: [Int: Scene] = [:]
    private var unplaced: Set<Int> = []

    private init(tree: AnyObject, display: CGRect, probe: @escaping PointProbe) {
        appPid = (tree as? [[String: Any]])?.first.flatMap(Self.pid(of:))
        self.display = display
        rawProbe = probe
    }

    /// Runs `recovery` with `probe`, and once more with corrected frames when
    /// a remote scene reported frames in its own space.
    static func recover(
        in tree: AnyObject,
        display: CGRect?,
        probe: @escaping PointProbe,
        recovery: (AnyObject, @escaping PointProbe) async throws -> AnyObject
    ) async throws -> Result {
        guard let display else { return Result(tree: try await recovery(tree, probe), advisory: nil) }
        let corrector = RemoteFrameCorrector(tree: tree, display: display, probe: probe)
        var recovered = try await recovery(tree) { try await corrector.probe($0) }
        await corrector.findScenes()
        if !corrector.scenes.isEmpty {
            recovered = try await recovery(corrector.treeWithSceneRoots(tree)) { try await corrector.probe($0) }
        }
        guard !corrector.unplaced.isEmpty, let roots = recovered as? [[String: Any]] else {
            return Result(tree: recovered, advisory: nil)
        }
        return Result(tree: roots.map(corrector.withoutUnknownFrames) as NSArray, advisory: unknownPlaceAdvisory)
    }

    /// Corrects the result of one hit-test at `point`.
    static func correct(
        _ hit: [String: Any],
        at point: CGPoint,
        tree: AnyObject,
        display: CGRect?,
        probe: @escaping PointProbe
    ) async -> [String: Any] {
        guard let display, let pid = pid(of: hit) else { return hit }
        let corrector = RemoteFrameCorrector(tree: tree, display: display, probe: probe)
        corrector.record(hit, at: point)
        await corrector.findScenes()
        if let scene = corrector.scenes[pid] { return moved(hit, by: scene.offset) }
        return corrector.withoutUnknownFrames(hit)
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

    private func findScenes() async {
        for pid in samples.keys.sorted() {
            switch await place(pid) {
            case .correct: break
            case .scene(let scene): scenes[pid] = scene
            case .unknown: unplaced.insert(pid)
            }
        }
    }

    private func place(_ pid: Int) async -> Placement {
        // A small element shows a small error, so it is the best one to check.
        let wrong = (samples[pid] ?? []).filter { !Self.contains($0.frame, $0.point) }
        guard let start = wrong.min(by: { Self.area($0.frame) < Self.area($1.frame) }) else { return .correct }
        // An element can accept touches outside its frame. Two opposite corners
        // show a wrong place in each direction, also for a large element.
        let inner = start.frame.insetBy(dx: min(Self.tolerance, start.frame.width / 4), dy: min(Self.tolerance, start.frame.height / 4))
        if await finds(start, at: CGPoint(x: inner.minX, y: inner.minY)),
           await finds(start, at: CGPoint(x: inner.maxX, y: inner.maxY)) { return .correct }
        // A root element contains most points, also in its own space, so only
        // the other elements show whether the process reports wrong frames.
        let largest = (samples[pid] ?? []).map { Self.area($0.frame) }.max() ?? 0
        let controls = (samples[pid] ?? []).filter { Self.area($0.frame) < largest }
        let matches = controls.count { Self.contains($0.frame, $0.point) }
        let failure = matches * 2 < controls.count ? Placement.unknown : .correct

        guard let (root, offset) = await findOffset(of: pid, from: start.point) else { return failure }
        if max(abs(offset.dx), abs(offset.dy)) <= Self.tolerance { return .correct }
        let middle = CGPoint(x: start.frame.midX + offset.dx, y: start.frame.midY + offset.dy)
        guard await finds(start, at: middle) else { return failure }
        return .scene(Scene(offset: offset, root: Self.moved(root.hit, by: offset)))
    }

    private func finds(_ sample: Sample, at point: CGPoint) async -> Bool {
        guard let hit = try? await rawProbe(point) else { return false }
        return CollapsedChildrenRecovery.identityKey(for: hit) == CollapsedChildrenRecovery.identityKey(for: sample.hit)
    }

    private func findOffset(of pid: Int, from start: CGPoint) async -> (root: Sample, offset: CGVector)? {
        let limits = display.insetBy(dx: 1, dy: 1)
        let left = await edge(of: pid, from: start.x, to: limits.minX) { CGPoint(x: $0, y: start.y) }
        let right = await edge(of: pid, from: start.x, to: limits.maxX) { CGPoint(x: $0, y: start.y) }
        let top = await edge(of: pid, from: start.y, to: limits.minY) { CGPoint(x: start.x, y: $0) }
        let bottom = await edge(of: pid, from: start.y, to: limits.maxY) { CGPoint(x: start.x, y: $0) }

        func sizeDifference(_ sample: Sample) -> CGFloat {
            abs(sample.frame.width - (right - left)) + abs(sample.frame.height - (bottom - top))
        }
        guard let root = (samples[pid] ?? []).min(by: { sizeDifference($0) < sizeDifference($1) }),
              let dx = await offset(
                  of: pid, edges: (left, right), limits: (limits.minX, limits.maxX), own: (root.frame.minX, root.frame.maxX),
                  across: (top, bottom), point: { CGPoint(x: $0, y: $1) }),
              let dy = await offset(
                  of: pid, edges: (top, bottom), limits: (limits.minY, limits.maxY), own: (root.frame.minY, root.frame.maxY),
                  across: (left, right), point: { CGPoint(x: $1, y: $0) }) else { return nil }
        return (root, CGVector(dx: dx, dy: dy))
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

    /// The offset along one axis, or nil when the edges do not show it.
    private func offset(
        of pid: Int,
        edges: (low: CGFloat, high: CGFloat),
        limits: (low: CGFloat, high: CGFloat),
        own: (low: CGFloat, high: CGFloat),
        across: (low: CGFloat, high: CGFloat),
        point: (CGFloat, CGFloat) -> CGPoint
    ) async -> CGFloat? {
        let fromLow = (edges.low - own.low).rounded()
        let fromHigh = (edges.high - own.high).rounded()
        let missing = (own.high - own.low) - (edges.high - edges.low)
        if abs(missing) <= Self.tolerance { return fromLow }
        guard missing > 0 else { return nil }

        // The scene continues outside the display on one side.
        switch (edges.low == limits.low, edges.high == limits.high) {
        case (true, false): return fromHigh
        case (false, true): return fromLow
        case (true, true): return nil
        case (false, false): break
        }

        // The scene of a popover includes the band of its arrow, but only the
        // arrow itself is hit there. The other edge is the correct one.
        for (line, offset) in [(edges.low - 4, fromHigh), (edges.high + 4, fromLow)] {
            for position in stride(from: across.low, through: across.high, by: 10)
            where await isHit(pid, at: point(line, position)) {
                return offset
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

    // MARK: - Nodes

    private static func pid(of node: [String: Any]) -> Int? {
        (node["pid"] as? NSNumber)?.intValue
    }

    private static func area(_ frame: CGRect) -> CGFloat {
        frame.width * frame.height
    }

    private func withoutUnknownFrames(_ node: [String: Any]) -> [String: Any] {
        var node = node
        if let pid = Self.pid(of: node), unplaced.contains(pid) {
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

    private static func moved(_ node: [String: Any], by offset: CGVector) -> [String: Any] {
        var node = node
        if let frame = CollapsedChildrenRecovery.rect(of: node)?.offsetBy(dx: offset.dx, dy: offset.dy) {
            node["AXFrame"] = NSStringFromRect(frame)
            node["frame"] = ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
        }
        if let children = node["children"] as? [[String: Any]] {
            node["children"] = children.map { moved($0, by: offset) }
        }
        return node
    }
}
