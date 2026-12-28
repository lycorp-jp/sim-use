// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// An element of a complete read with the point to touch, for a device that is
/// asked who is at that point before the touch is sent.
public struct TouchTarget {
    public let element: AccessibilityElement
    public private(set) var point: CoordinatePair
    public let advisory: CommandAdvisory?
    private let isChosenByValue: Bool

    /// `touch` says where a finger goes: a tap to the switch of a row, a long
    /// press to the middle.
    public init(
        roots: [AccessibilityElement], query: AccessibilityQuery, targeting: TapTargetingOptions,
        touch: AccessibilityTargetResolver.TouchPolicy = .activation
    ) throws {
        let found = try AccessibilityTargetResolver.resolveTarget(
            roots: roots, query: query, elementType: targeting.elementType,
            frameFilter: IOSSimTapCommand.frameFilter(from: targeting), touch: touch)
        if let place = OffScreenTarget(
            point: (found.x, found.y), frame: found.frame.rounded, screen: OutlineFormatter.screenFrame(of: roots)) {
            throw ElementResolutionError.offScreen(query, place)
        }
        (element, point, advisory) = (found.element, CoordinatePair(x: found.x, y: found.y), found.advisory)
        if case .value = query { isChosenByValue = true } else { isChosenByValue = false }
    }

    private init(_ element: AccessibilityElement, at point: CoordinatePair) {
        (self.element, self.point, advisory, isChosenByValue) = (element, point, nil, false)
    }

    private init(_ element: AccessibilityElement, touch: AccessibilityTargetResolver.TouchPolicy) throws {
        guard let frame = element.frame else { throw AliasVerification.Failure("control has no place") }
        self.element = element
        point = (touch == .activation ? element.activationInFrame : nil).map { CoordinatePair(x: $0.x, y: $0.y) }
            ?? CoordinatePair(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
        (advisory, isChosenByValue) = (nil, false)
    }

    /// The element that had a number in the last read. `hitTest` gives the
    /// element that the device finds at a point, and `read` a complete read.
    public static func numbered(
        _ entry: OutlineCache.Payload.Entry, in cached: OutlineCache.Payload, touch: AccessibilityTargetResolver.TouchPolicy,
        hitTest: (CoordinatePair) async throws -> AccessibilityElement?, read: () async throws -> [AccessibilityElement]
    ) async throws -> (target: TouchTarget, advisory: CommandAdvisory?) {
        let verification = AliasVerification(target: entry, cached: cached, touchesActivationPoint: touch == .activation)
        func payload(_ roots: [AccessibilityElement]) -> OutlineCache.Payload {
            OutlineCache.makePayload(outline: OutlineFormatter.render(tree: roots), udid: cached.udid, processID: roots.first?.pid)
        }
        // The element did not move and nothing is in front of it: no read of all elements.
        let centre = CoordinatePair(x: Double(entry.x), y: Double(entry.y))
        if verification.shouldProbe, (try? OffScreenTargetError.check(entry, point: (entry.x, entry.y), screen: cached.screen)) != nil,
           let hit = try? await hitTest(centre), verification.matchesPoint(payload([hit])), hit.takesTouch(at: centre, touch) {
            return (TouchTarget(hit, at: centre), nil)
        }
        let roots = try await read()
        let live = payload(roots)
        let match = try verification.resolve(in: live)
        // A parent can have the same role, name and frame.
        guard let element = match.sourceIndex.flatMap({ OutlineFormatter.element(at: $0, in: roots) }) else {
            throw AliasVerification.Failure("control changed or ambiguous")
        }
        let target = try TouchTarget(element, touch: touch)
        try OffScreenTargetError.check(match, point: (Int(target.point.x.rounded()), Int(target.point.y.rounded())), screen: live.screen)
        return try await target.confirmed(hitTest: hitTest)
    }

    /// The target with a point where a touch goes to the element. Throws when
    /// there is none.
    public func confirmed(
        hitTest: (CoordinatePair) async throws -> AccessibilityElement?
    ) async throws -> (target: TouchTarget, advisory: CommandAdvisory?) {
        let hit = try await hitTest(point)
        do {
            return (self, try check(hit: hit))
        } catch {
            if let box = webBox, let hit = try await hitTest(box.point), Self.isSame(hit, element) {
                return (box, try box.check(hit: hit))
            }
            guard let hit else { throw error }
            if isTextOfWebBox(hit) { return (self, advisory) }
            guard isInSearchBar(hit) else { throw error }
            return (self, CommandAdvisory.merged([
                advisory,
                CommandAdvisory(
                    kind: .outerControlAtPoint,
                    message: "At the touch point of \(CoveredTarget.describe(element)) the device names only \(CoveredTarget.describe(hit)) around it. Check the result."),
            ].compactMap { $0 }))
        }
    }

    /// The frame of a web checkbox also has its text, and there can be a link
    /// in the middle of that. The box itself is at the start.
    private var webBox: TouchTarget? {
        guard isWebBox, let frame = element.frame else { return nil }
        var box = self
        box.point = CoordinatePair(x: frame.x + min(frame.width, frame.height) / 2, y: point.y)
        return box
    }

    private var isWebBox: Bool {
        ["CheckBox", "RadioButton"].contains(element.type) && element.traits?.contains("WebContent") == true
    }

    /// A page can hide the box and draw its own. A touch on the text does the same.
    private func isTextOfWebBox(_ hit: AccessibilityElement) -> Bool {
        guard isWebBox, hit.type == "StaticText", hit.pid == element.pid, let text = hit.normalizedLabel else { return false }
        // WebKit rounds the two frames in different ways.
        return element.normalizedLabel?.contains(text) == true && Self.contains(element, hit, tolerance: 1)
    }

    /// Where a search bar hides its field, a hit test ends at the bar and does
    /// not name the button in it. Do not accept other elements: the frames do
    /// not tell a button in an element from one behind it.
    private func isInSearchBar(_ hit: AccessibilityElement) -> Bool {
        element.type == "Button" && hit.pid == element.pid && Self.contains(hit, element)
            && hit.traits.map { $0.contains("SearchField") || $0.contains("TextEntry") } == true
    }

    private static func contains(_ outer: AccessibilityElement, _ inner: AccessibilityElement, tolerance: Double = 0) -> Bool {
        guard let outer = outer.frame, let inner = inner.frame else { return false }
        return inner.x >= outer.x - tolerance && inner.y >= outer.y - tolerance
            && inner.x + inner.width <= outer.x + outer.width + tolerance
            && inner.y + inner.height <= outer.y + outer.height + tolerance
    }

    /// Throws when a touch at `point` goes to something else than the element
    /// or a part of it. `hit` is the element that the device finds there.
    public func check(hit: AccessibilityElement?) throws -> CommandAdvisory? {
        guard let hit else { throw TouchTargetError(target: element, point: point, front: nil) }
        if Self.isSame(hit, element) {
            guard !isChosenByValue || hit.AXValue == element.AXValue else {
                throw TouchTargetError(target: element, point: point, front: hit, isChanged: true)
            }
            return advisory
        }
        guard (element.children ?? []).contains(where: { $0.flattened().contains { Self.isSame($0, hit) } }) else {
            throw TouchTargetError(target: element, point: point, front: hit)
        }
        guard hit.isActionable else { return advisory }
        return CommandAdvisory.merged([
            advisory,
            CommandAdvisory(
                kind: .innerControlTapped,
                message: "The touch point of \(CoveredTarget.describe(element)) is on \(CoveredTarget.describe(hit)) inside it, so the tap went to that control."),
        ].compactMap { $0 })
    }

    /// Two processes can have equal elements at the same place.
    private static func isSame(_ a: AccessibilityElement, _ b: AccessibilityElement) -> Bool {
        a.pid == b.pid && CoveredTarget.isSame(a, b)
    }
}

extension AccessibilityQuery {
    /// Nil when `targeting` names no element.
    public init?(_ targeting: TapTargetingOptions) {
        if let id = targeting.elementID {
            self = .id(id)
        } else if let label = targeting.elementLabel {
            self = .label(label)
        } else if let value = targeting.elementValue {
            self = .value(value)
        } else if let labelContains = targeting.labelContains {
            self = .labelContains(labelContains)
        } else if let labelRegex = targeting.labelRegex {
            self = .labelRegex(pattern: labelRegex)
        } else {
            return nil
        }
    }
}

struct TouchTargetError: LocalizedError, HintProviding, CodeProviding {
    let target: AccessibilityElement
    let point: CoordinatePair
    /// Nil when the device finds nothing at the point.
    let front: AccessibilityElement?
    /// The target is there, but not with the value that selected it.
    var isChanged = false

    var code: String { isChanged ? "target_changed" : "target_not_at_point" }

    var errorDescription: String? {
        if isChanged {
            return "The value of \(CoveredTarget.describe(target)) changed from '\(target.AXValue ?? "")' to '\(front?.AXValue ?? "")' before the touch. Nothing was sent."
        }
        let found = front.map(CoveredTarget.describe) ?? "nothing"
        return "At the touch point (\(Int(point.x.rounded())), \(Int(point.y.rounded()))) of \(CoveredTarget.describe(target)) the device finds \(found). Nothing was sent."
    }

    var hint: String? {
        isChanged ? "Run `sim-use ui`, and tap again if the element still needs it." : "Close or scroll away what is in front, then run `sim-use ui` and tap again. If a screenshot shows the target there, use `sim-use tap --point`."
    }
}

private extension AccessibilityElement {
    /// Whether the answer of a hit test at the centre is enough for a touch
    /// there. The activation point can be somewhere else since the last read,
    /// and nobody asked who is there. A web page can have more elements with
    /// this name now, and only a complete read finds them.
    func takesTouch(at centre: CoordinatePair, _ touch: AccessibilityTargetResolver.TouchPolicy) -> Bool {
        guard traits?.contains("WebContent") != true else { return false }
        guard touch == .activation, let point = activationInFrame else { return true }
        // The centre comes from a rounded frame.
        return abs(point.x.rounded() - centre.x) <= 1 && abs(point.y.rounded() - centre.y) <= 1
    }
}

private extension AccessibilityElement.Frame {
    var rounded: Outline.Frame {
        Outline.Frame(x: Int(x.rounded()), y: Int(y.rounded()), width: Int(width.rounded()), height: Int(height.rounded()))
    }
}
