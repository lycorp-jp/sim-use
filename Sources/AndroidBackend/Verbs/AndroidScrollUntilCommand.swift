// SPDX-License-Identifier: Apache-2.0
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import ArgumentParser
import Foundation
import SimUseCore

/// Linux top-level command. The scoped Android scroll keeps its original flags.
package struct AndroidScrollUntilCommand: SimUseExecutableCommand {
    package static let configuration = ScrollOptions.configuration

    @OptionGroup var device: AndroidDeviceOptions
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
        let controller = AndroidDeviceController()
        return try await ScrollEngine.run(
            options, udid: udid, quiet: AndroidWaitCommand.defaultQuiet,
            fetch: { _ in
                let frame = try controller.observe(serial: udid)
                var region = ScrollRegion()
                // The bridge reports IME visibility but no keyboard bounds.
                region.unlocatedKeyboard = try controller.bridge(serial: udid).keyboardState().visible
                var stack = [frame.root]
                while let node = stack.popLast() {
                    if node.visibleToUser && node.scrollable {
                        let rect = node.boundsInScreen
                        region.containers.append(CGRect(x: rect.left, y: rect.top,
                                                        width: rect.right - rect.left, height: rect.bottom - rect.top))
                    }
                    stack.append(contentsOf: node.children)
                }
                let payload = OutlineCache.makePayload(outline: frame.outline, udid: udid, appPackage: frame.root.package)
                return ScrollScreen(outline: frame.outline, payload: payload, region: region)
            },
            swipe: { start, end in
                try controller.bridge(serial: udid).swipe(
                    startX: Int(start.x), startY: Int(start.y), endX: Int(end.x), endY: Int(end.y), durationMs: 500)
            })
    }
}
