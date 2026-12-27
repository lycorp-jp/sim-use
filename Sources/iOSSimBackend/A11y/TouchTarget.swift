// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// An element of a complete read with the point to touch, for a device that is
/// asked who is at that point before the touch is sent.
public struct TouchTarget {
    public let element: AccessibilityElement
    public let point: CoordinatePair
    public let advisory: CommandAdvisory?
    private let isChosenByValue: Bool

    public init(roots: [AccessibilityElement], query: AccessibilityQuery, targeting: TapTargetingOptions) throws {
        let found = try AccessibilityTargetResolver.resolveTarget(
            roots: roots, query: query, elementType: targeting.elementType,
            frameFilter: IOSSimTapCommand.frameFilter(from: targeting), touch: .activation)
        if let place = OffScreenTarget(
            point: (found.x, found.y), frame: found.frame.rounded, screen: OutlineFormatter.screenFrame(of: roots)) {
            throw ElementResolutionError.offScreen(query, place)
        }
        (element, point, advisory) = (found.element, CoordinatePair(x: found.x, y: found.y), found.advisory)
        if case .value = query { isChosenByValue = true } else { isChosenByValue = false }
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

private extension AccessibilityElement.Frame {
    var rounded: Outline.Frame {
        Outline.Frame(x: Int(x.rounded()), y: Int(y.rounded()), width: Int(width.rounded()), height: Int(height.rounded()))
    }
}
