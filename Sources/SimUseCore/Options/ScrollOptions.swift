// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import ArgumentParser
import Foundation

package enum ScrollDirection: String, ExpressibleByArgument, CaseIterable, Sendable {
    case down, up, left, right
}

package struct ScrollOptions: ParsableArguments {
    package static let configuration = CommandConfiguration(
        commandName: "scroll",
        abstract: "Scroll once or until a visible element matches. Down shows content below.",
        discussion: """
        sim-use scroll down --until "Option 28"
        sim-use scroll up --until-id sheet-row-13 --max-scrolls 4
        sim-use scroll down --until "Privacy" --in 390,180,320,660

        All supplied conditions must match the same element. Returns all matches \
        on the first matching screen without tapping. The initial screen counts as zero scrolls.
        """
    )

    @Argument(help: "Where to look, opposite to finger travel.") var direction: ScrollDirection
    @Option(help: "Exact label, for example 'Option 28'.") var until: String?
    @Option(name: .customLong("until-id"), help: "Accessibility identifier or Android resource id.") var id: String?
    @Option(name: .customLong("until-label-contains"), help: "Substring of the label.") var contains: String?
    @Option(name: .customLong("until-label-regex"), help: "Regular expression for the label.") var regex: String?
    @Option(name: .customLong("until-value"), help: "Element value.") var value: String?
    @Option(help: "Narrow a target to an outline role.") var elementType: String?
    @Option(name: .customLong("in"), help: "Limit the gesture and matches to x,y,width,height in ui coordinates.")
    var area: String?
    @Option(help: "Maximum number of scrolls with a target (default 6).") var maxScrolls: Int?
    @Option(help: "Total search time in seconds with a target (default 15, and 45 on a physical iPhone or iPad).") package var timeout: Double?

    package init() {}

    var selector: WaitSelector {
        WaitSelector(id: id, label: until, labelContains: contains, labelRegex: regex, value: value, elementType: elementType)
    }

    var rectangle: CGRect? {
        get throws {
            guard let area else { return nil }
            let fields = area.split(separator: ",", omittingEmptySubsequences: false).map { Double($0) }
            guard fields.count == 4, let x = fields[0], let y = fields[1], let w = fields[2], let h = fields[3],
                  x >= 0, y >= 0, w > 0, h > 0, (x + w).isFinite, (y + h).isFinite else {
                throw ValidationError("--in expects x,y,width,height with a positive width and height.")
            }
            return CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: w, height: h))
        }
    }

    package mutating func validate() throws {
        if selector.isEmpty && (elementType != nil || maxScrolls != nil || timeout != nil) {
            throw ValidationError("--element-type, --max-scrolls and --timeout require a target such as --until.")
        }
        if let maxScrolls, maxScrolls <= 0 { throw ValidationError("--max-scrolls must be positive.") }
        if let timeout, !timeout.isFinite || timeout <= 0 { throw ValidationError("--timeout must be positive and finite.") }
        _ = try rectangle
        _ = try selector.matches(in: [])
    }
}
