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
        let clock = ContinuousClock()
        let start = clock.now
        var result = try await WaitEngine.run(
            wait.request(defaultQuiet: Self.defaultQuiet),
            now: { (clock.now - start).seconds },
            sleep: { try await Task.sleep(for: .seconds($0)) },
            fetch: {
                // The same read and the same outline as `ui`, so a name
                // the agent saw there is the name it can wait for. The
                // alias cache is not written: the caller's `@N` numbers
                // come from their last `ui` and must survive a wait.
                let roots = try await AccessibilityFetcher.fetchAccessibilityElements(for: udid, logger: logger)
                let outline = OutlineFormatter.render(tree: roots)
                return WaitSnapshot(appLabel: outline.appLabel, entries: outline.entries)
            }
        )
        result.platform = "ios"
        return result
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
