// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import ArgumentParser
import Foundation
import FBControlCore
import FBSimulatorControl
import SimUseCore

package struct IOSSimScrollCommand: SimUseExecutableCommand {
    package static let configuration = ScrollOptions.configuration

    @OptionGroup var device: DeviceOptions
    @OptionGroup var options: ScrollOptions
    @OptionGroup var json: JSONOutputOptions

    package init() {}
    package var jsonOutput: Bool { json.enabled }
    package var simulatorUDIDForDaemon: String? { device.resolved }
    package var daemonAllowsTransientRetry: Bool { false }

    package mutating func resolveDeferredArguments() throws { try device.resolve() }

    package func execute() async throws -> ScrollResult {
        try await Self.perform(udid: device.resolved, options: options)
    }

    package func format(_ result: ScrollResult) -> CommandOutput { result.output(for: options) }

    package static func perform(udid: String, options: ScrollOptions) async throws -> ScrollResult {
        let logger = SimUseLogger()
        try await performEssentialSetup(logger: logger)
        try await performGlobalSetup(logger: logger)
        try await RoutingDisplayGuard.assertTouchInputReachesApp(udid: udid, verb: "scroll", logger: logger)
        var calibration: OrientationCalibration?
        return try await ScrollEngine.run(
            options, udid: udid, quiet: IOSSimWaitCommand.defaultQuiet,
            fetch: { read in
                let fetched = try await AccessibilityFetcher.fetchAccessibilityInfo(
                    for: udid, logger: logger, includeRaw: false, deepRead: read.mode)
                calibration = fetched.calibration
                var region = ScrollRegion()
                let (outline, app, pid) = IOSSimDescribeUICommand.render(fetched, udid: udid) {
                    region = scrollRegion(in: $0)
                }
                return read.screen(
                    outline: outline, udid: udid, region: region, orientation: calibration?.orientation.rawValue,
                    appPackage: app, processID: pid, report: fetched.deepRead)
            },
            swipe: { start, end in
                guard let calibration else { throw ValidationError("No display calibration for scrolling.") }
                let a = calibration.hidPoint(x: start.x, y: start.y)
                let b = calibration.hidPoint(x: end.x, y: end.y)
                let event = SimulatorHIDEvent.swipe(a.x, yStart: a.y, xEnd: b.x, yEnd: b.y, delta: 10, duration: 0.5)
                try await HIDInteractor.performHIDEvent(event, for: udid, logger: logger)
            })
    }

    enum AreaKind { case container, panel }

    static func areaKind(_ node: AccessibilityElement) -> AreaKind? {
        switch node.type {
        case "ScrollArea", "ScrollView", "Table", "CollectionView", "WebArea": .container
        case "Sheet", "Popover", "Alert": .panel
        default: nil
        }
    }

    package static func scrollRegion(in roots: [AccessibilityElement]) -> ScrollRegion {
        var result = ScrollRegion()
        result.checkEdgeBands = true
        result.controlRoles = AccessibilityElement.actionableTypes.union(["Slider", "TextArea"])
        result.checkColumns = true
        var suggestions = CGRect.null
        var stack = roots
        while let node = stack.popLast() {
            stack.append(contentsOf: node.children ?? [])
            let rect = node.frame.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? .null
            if node.traits?.contains("AutoCorrectCandidate") == true { suggestions = suggestions.union(rect) }
            switch areaKind(node) {
            case .container: if !rect.isEmpty { result.containers.append(rect) }
            case .panel: result.panels.append(rect)
            case nil: if node.type == "Keyboard" { result.keyboard = rect }
            }
        }
        // "More suggestions" is at the end of the row and has no trait.
        if !suggestions.isNull { result.suggestions = [suggestions.insetBy(dx: -50, dy: 0)] }
        result.unlocatedKeyboard = result.keyboard == nil && SoftKeyboardDetector.classify(elements: roots).visible
        return result
    }
}
