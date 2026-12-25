// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import AndroidBackend
import iOSSimBackend
import SimUseCore

struct Scroll: SimUseExecutableCommand {
    static let configuration = ScrollOptions.configuration

    @OptionGroup var device: DeviceOptions
    @OptionGroup var options: ScrollOptions
    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }
    var simulatorUDIDForDaemon: String? { device.resolved }
    var daemonAllowsTransientRetry: Bool { false }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    func execute() async throws -> ScrollResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try await AndroidScrollUntilCommand.perform(udid: device.resolved, options: options)
        case .iOSDevice:
            throw TargetCapabilityError.physicalIOS(
                verb: "scroll", reason: "scrolling needs coordinate input.",
                alternative: "Scroll on the device, then run sim-use ui.")
        case .iOSSim, .none:
            return try await IOSSimScrollCommand.perform(udid: device.resolved, options: options)
        }
    }

    func format(_ result: ScrollResult) -> CommandOutput { result.output(for: options) }
}
