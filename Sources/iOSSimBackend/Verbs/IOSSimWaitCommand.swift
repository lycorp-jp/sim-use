// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// `sim-use ios wait` — read the simulator's screen until a condition
/// holds. The cross-platform top-level `wait` forwards here for
/// simulator UDIDs.
public struct IOSSimWaitCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "wait",
        abstract: "Wait for an element to appear or go away, or for the screen to stop changing.",
        discussion: WaitOptions.discussion
    )

    /// Push and sheet animations run for 0.3 to 0.5 s, and their final
    /// frames are in the accessibility tree from the start. Half a second
    /// without a change covers them.
    public static let defaultQuiet: TimeInterval = 0.5

    @OptionGroup public var device: DeviceOptions

    @OptionGroup public var wait: WaitOptions

    @OptionGroup public var deepRead: DeepReadOptions

    @OptionGroup public var json: JSONOutputOptions

    public var jsonOutput: Bool { json.enabled }

    public init() {}

    public typealias ExecutionResult = WaitResult

    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
    }

    public func validate() throws {
        try wait.validateOptions()
    }

    public var simulatorUDIDForDaemon: String? { device.resolved }

    /// A wait reads the screen many times and can run for the whole
    /// timeout; replaying it after a transient error would double that.
    public var daemonAllowsTransientRetry: Bool { false }

    public func execute() async throws -> ExecutionResult {
        let logger = SimUseLogger()
        try await setup(logger: logger)
        try await performGlobalSetup(logger: logger)

        let udid = device.resolved
        let deepReadMode = deepRead.mode(afterLastReadOf: udid)
        let clock = ContinuousClock()
        let start = clock.now
        var result = try await WaitEngine.run(
            wait.request(defaultQuiet: Self.defaultQuiet),
            now: { (clock.now - start).seconds },
            sleep: { try await HostWait.poll(for: .seconds($0)) },
            fetch: {
                // The same read as `ui`. The alias cache is not written:
                // `wait` must not renumber the caller's `@N`.
                let fetched = try await AccessibilityFetcher.fetchAccessibilityInfo(
                    for: udid, logger: logger, includeRaw: false, deepRead: deepReadMode)
                let decoder = JSONDecoder()
                let tree: [AccessibilityElement]
                if let roots = try? decoder.decode([AccessibilityElement].self, from: fetched.data) {
                    tree = roots
                } else {
                    tree = [try decoder.decode(AccessibilityElement.self, from: fetched.data)]
                }
                return Self.snapshot(
                    tree: tree,
                    routing: fetched.routing,
                    interfaceSize: fetched.calibration?.uiScreenSize()
                )
            }
        )
        result.platform = "ios"
        return result
    }

    /// The outline `ui` would print for this tree. Off the main display the
    /// interface size comes from CoreDevice, as in `ui`: a rotated
    /// secondary display keeps its panel-portrait root frame, and without
    /// the real size the formatter drops elements it takes for off-screen.
    static func snapshot(
        tree: [AccessibilityElement],
        routing: RoutingDisplay,
        interfaceSize: (width: Double, height: Double)?
    ) -> WaitSnapshot {
        var screenSize: (width: Double, height: Double)?
        if case .secondary = routing { screenSize = interfaceSize }
        let outline = OutlineFormatter.render(tree: tree, screenSize: screenSize)
        return WaitSnapshot(appLabel: outline.appLabel, entries: outline.entries)
    }

    public func format(_ result: ExecutionResult) -> CommandOutput {
        .line(result.line)
    }
}

private extension Duration {
    var seconds: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
