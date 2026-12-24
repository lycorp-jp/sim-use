// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// `sim-use android wait` — read the Android screen until a condition
/// holds. The cross-platform top-level `wait` forwards here for adb
/// serials.
public struct AndroidWaitCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "wait",
        abstract: "Wait for an element to appear or go away, or for the screen to stop changing.",
        discussion: WaitOptions.discussion
    )

    /// A read takes about 0.1 s, but the tree does not follow a
    /// transition frame by frame: its frames can stand still for 0.3 s in
    /// the middle of a slide. Half a second covers system transitions.
    public static let defaultQuiet: TimeInterval = 0.5

    @OptionGroup public var device: AndroidDeviceOptions

    @OptionGroup public var wait: WaitOptions

    @Flag(name: .customLong("json"), help: "Emit the unified `{ok, data}` envelope with the condition, the seconds waited and the matched element.")
    public var jsonOutput: Bool = false

    public init() {}

    public typealias ExecutionResult = WaitResult

    public var simulatorUDIDForDaemon: String? { device.resolved }

    /// A wait reads the screen many times and can run for the whole
    /// timeout; replaying it after a transient error would double that.
    public var daemonAllowsTransientRetry: Bool { false }

    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
    }

    public func validate() throws {
        try wait.validateOptions()
    }

    public func execute() async throws -> ExecutionResult {
        try await Self.performWait(udid: device.resolved, request: wait.request(defaultQuiet: Self.defaultQuiet))
    }

    public func format(_ result: ExecutionResult) -> CommandOutput {
        .line(result.line)
    }

    public static func performWait(
        udid: String,
        request: WaitRequest,
        controller: AndroidDeviceController = AndroidDeviceController()
    ) async throws -> WaitResult {
        let clock = ContinuousClock()
        let start = clock.now
        var result = try await WaitEngine.run(
            request,
            now: { (clock.now - start).seconds },
            sleep: { try await HostWait.poll(for: .seconds($0)) },
            fetch: {
                // `writeCache: false`: the caller's `@N` numbers come from
                // their last `ui` and must survive a wait.
                let ui = try controller.describeUI(serial: udid, includeRaw: false, writeCache: false)
                return WaitSnapshot(appLabel: ui.appLabel, entries: ui.entries)
            }
        )
        result.platform = "android"
        return result
    }
}

private extension Duration {
    var seconds: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
