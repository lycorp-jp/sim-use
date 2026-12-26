// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// A target whose tap point is outside the screen, because only a part of it
/// shows, or nothing. HID moves such a point to the edge of the screen, where
/// the touch goes to something else or to nothing.
///
/// Work record: docs/ai/062-off-screen-tap/000-plan.md.
public struct OffScreenTarget: Equatable, Sendable {
    let x: Int
    let y: Int
    let frame: Outline.Frame
    let screen: Outline.Frame

    /// Nil when the point is on `screen`, or when the size of the screen is unknown.
    init?(point: (x: Double, y: Double), frame: Outline.Frame, screen: Outline.Frame) {
        guard screen.width > 0, screen.height > 0 else { return nil }
        let isInside = point.x >= 0 && point.y >= 0
            && point.x < Double(screen.width) && point.y < Double(screen.height)
        guard !isInside else { return nil }
        x = Int(point.x.rounded())
        y = Int(point.y.rounded())
        self.frame = frame
        self.screen = screen
    }

    /// The part of the frame that is on the screen.
    var visible: Outline.Frame? {
        let left = max(frame.x, 0), top = max(frame.y, 0)
        let right = min(frame.x + frame.width, screen.width), bottom = min(frame.y + frame.height, screen.height)
        guard left < right, top < bottom else { return nil }
        return Outline.Frame(x: left, y: top, width: right - left, height: bottom - top)
    }

    func message(for name: String) -> String {
        let place = "A tap on it goes to (\(x),\(y)), outside the \(screen.width)x\(screen.height) screen."
        guard let visible else { return "\(name) is outside the screen. \(place)" }
        return "\(name) is only partly on the screen. \(place) The part that shows is "
            + "(\(visible.x),\(visible.y) \(visible.width)x\(visible.height))."
    }

    /// `until` is the option of `scroll` that finds the target.
    func hint(until: (option: String, value: String)?) -> String {
        let direction = y >= screen.height ? "down" : y < 0 ? "up" : x >= screen.width ? "right" : "left"
        var command = "sim-use scroll \(direction)"
        if let until, until.value.count <= 60, !until.value.contains(where: \.isNewline) {
            command += " \(until.option) '\(until.value.replacingOccurrences(of: "'", with: #"'\''"#))'"
        }
        let hint = "Scroll it into view, for example with `\(command)`. Then run the command again."
        return visible == nil ? hint
            : hint + " To touch the part that shows, tap coordinates in it. Another control can be in front of it."
    }
}

/// `tap @N` on such a target.
struct OffScreenTargetError: LocalizedError, HintProviding {
    let target: OutlineCache.Payload.Entry
    let place: OffScreenTarget

    /// Throws when a tap on `target` at `point` misses `screen`.
    static func check(
        _ target: OutlineCache.Payload.Entry, point: (x: Int, y: Int), screen: OutlineCache.Payload.Size
    ) throws {
        let frame = Outline.Frame(x: target.x - target.w / 2, y: target.y - target.h / 2, width: target.w, height: target.h)
        let screen = Outline.Frame(x: 0, y: 0, width: screen.width, height: screen.height)
        if let place = OffScreenTarget(point: (Double(point.x), Double(point.y)), frame: frame, screen: screen) {
            throw OffScreenTargetError(target: target, place: place)
        }
    }

    var errorDescription: String? {
        place.message(for: "\(target.role) \"\(target.label.prefix(48))\"") + " Nothing was sent."
    }

    var hint: String? {
        if let id = target.uniqueId, !id.isEmpty { return place.hint(until: ("--until-id", id)) }
        return place.hint(until: target.label.isEmpty ? nil : ("--until", target.label))
    }
}
