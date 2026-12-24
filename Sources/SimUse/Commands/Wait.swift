// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore
import AndroidBackend
import iOSSimBackend

/// Top-level cross-platform `wait` verb. Owns the flag surface, resolves
/// the target platform, then delegates to `IOSSimWaitCommand` for
/// simulator UDIDs and `AndroidWaitCommand.performWait` for adb serials.
struct Wait: SimUseExecutableCommand {
    typealias ExecutionResult = WaitResult

    static let configuration = CommandConfiguration(
        commandName: "wait",
        abstract: "Wait for an element to appear or go away, or for the screen to stop changing.",
        discussion: WaitOptions.discussion
    )

    @OptionGroup var device: DeviceOptions

    @OptionGroup var wait: WaitOptions

    @OptionGroup var deepRead: DeepReadOptions

    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    func validate() throws {
        try wait.validateOptions()
    }

    var simulatorUDIDForDaemon: String? { device.resolved }

    var daemonAllowsTransientRetry: Bool { false }

    func execute() async throws -> ExecutionResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try await AndroidWaitCommand.performWait(
                udid: device.resolved,
                request: wait.request(defaultQuiet: AndroidWaitCommand.defaultQuiet)
            )
        case .iOSDevice:
            throw TargetCapabilityError.physicalIOS(
                verb: "wait",
                reason: "waiting is implemented for simulators and Android only.",
                alternative: "Re-run `sim-use ui` until the outline shows the state you expect."
            )
        case .iOSSim, .none:
            return try await makeIOSSubcommand().execute()
        }
    }

    /// Construct the backend command and copy every parsed flag across.
    /// A missed field stays in ArgumentParser's wrapper-definition state
    /// and traps on first read — pinned by `ForwarderInitializationGuardTests`.
    func makeIOSSubcommand() -> IOSSimWaitCommand {
        var sub = IOSSimWaitCommand()
        sub.device = device
        sub.wait = wait
        sub.deepRead = deepRead
        sub.json = json
        return sub
    }

    func format(_ result: ExecutionResult) -> CommandOutput {
        .line(result.line)
    }
}
