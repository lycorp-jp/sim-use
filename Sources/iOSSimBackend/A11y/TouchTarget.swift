// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// An element of a complete read with the point to touch, for a device that is
/// asked who is at that point before the touch is sent.
public struct TouchTarget {
    public let element: AccessibilityElement
    public let point: CoordinatePair
    public let advisory: CommandAdvisory?

    public init(roots: [AccessibilityElement], query: AccessibilityQuery, targeting: TapTargetingOptions) throws {
        let found = try AccessibilityTargetResolver.resolveTarget(
            roots: roots, query: query, elementType: targeting.elementType,
            frameFilter: IOSSimTapCommand.frameFilter(from: targeting), touch: .activation)
        if let place = OffScreenTarget(
            point: (found.x, found.y), frame: found.frame.rounded, screen: OutlineFormatter.screenFrame(of: roots)) {
            throw ElementResolutionError.offScreen(query, place)
        }
        (element, point, advisory) = (found.element, CoordinatePair(x: found.x, y: found.y), found.advisory)
    }

    /// Throws when a touch at `point` goes to something else than the element
    /// or a part of it. `hit` is the element that the device finds there.
    public func check(hit: AccessibilityElement?) throws -> CommandAdvisory? {
        guard let hit, !CoveredTarget.isSame(hit, element) else {
            if hit == nil { throw TouchTargetError(target: element, point: point, front: nil) }
            return advisory
        }
        guard element.flattened().contains(where: { CoveredTarget.isSame($0, hit) }) else {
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

    var code: String { "target_not_at_point" }

    var errorDescription: String? {
        let found = front.map(CoveredTarget.describe) ?? "nothing"
        return "At the touch point (\(Int(point.x.rounded())), \(Int(point.y.rounded()))) of \(CoveredTarget.describe(target)) the device finds \(found). Nothing was sent."
    }

    var hint: String? {
        "Close or scroll away what is in front, then run `sim-use ui` and tap again. If a screenshot shows the target there, use `sim-use tap --point`."
    }
}

private extension AccessibilityElement.Frame {
    var rounded: Outline.Frame {
        Outline.Frame(x: Int(x.rounded()), y: Int(y.rounded()), width: Int(width.rounded()), height: Int(height.rounded()))
    }
}
