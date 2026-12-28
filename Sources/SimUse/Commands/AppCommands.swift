// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore
import AndroidBackend
import iOSSimBackend
import iOSDeviceBackend

/// Top-level `launch`, `terminate` and `install`: the platform comes from the device.
struct Launch: SimUseExecutableCommand {
    static let configuration = CommandConfiguration(
        abstract: AppControlHelp.launch, discussion: AppControlHelp.launchDiscussion)

    @Argument(help: ArgumentHelp(AppControlHelp.appId)) var appId: String
    @Flag(name: .customLong("restart"), help: ArgumentHelp(AppControlHelp.restart)) var restart = false
    @Argument(parsing: .postTerminator, help: ArgumentHelp(AppControlHelp.arguments)) var appArguments: [String] = []
    @OptionGroup var device: DeviceOptions
    @OptionGroup var settle: SettleOptions
    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }
    var simulatorUDIDForDaemon: String? { device.resolved }
    var daemonAllowsTransientRetry: Bool { false }
    mutating func resolveDeferredArguments() throws { try device.resolve(allowPhysical: true) }

    func execute() async throws -> AppControl.LaunchResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try await AndroidApps.launch(appId, arguments: appArguments, restart: restart, serial: device.resolved, settle: settle)
        case .iOSDevice:
            let apps = DeviceApps(udid: device.resolved)
            var watch = PhysicalActionSettle.begin(udid: device.resolved, options: settle)
            var result = try apps.launch(appId, arguments: appArguments, restart: restart)
            if let pid = result.pid, watch != nil {
                let wait = LaunchedAppWait(limit: 1.5, isRunning: { true })
                watch?.launch = (pid, wait)
                result.settle = await watch?.observe()
                result.otherAppInFront = wait.otherApp
                if let now = try? apps.snapshot(), now.appsByPid[pid] != appId {
                    throw AppControlError.exitedAfterLaunch(appId)
                }
            }
            return result
        case .iOSSim, .none:
            return try await IOSSimApps.launch(appId, arguments: appArguments, restart: restart, udid: device.resolved, settle: settle)
        }
    }

    func format(_ result: AppControl.LaunchResult) -> CommandOutput { result.output }
}

struct Terminate: SimUseExecutableCommand {
    static let configuration = CommandConfiguration(
        abstract: AppControlHelp.terminate, discussion: AppControlHelp.terminateDiscussion)

    @Argument(help: ArgumentHelp(AppControlHelp.appId)) var appId: String
    @OptionGroup var device: DeviceOptions
    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }
    var simulatorUDIDForDaemon: String? { device.resolved }
    var daemonAllowsTransientRetry: Bool { false }
    mutating func resolveDeferredArguments() throws { try device.resolve(allowPhysical: true) }

    func execute() async throws -> AppControl.TerminateResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try AndroidApps.terminate(appId, serial: device.resolved)
        case .iOSDevice:
            return try DeviceApps(udid: device.resolved).terminate(appId)
        case .iOSSim, .none:
            return try IOSSimApps.terminate(appId, udid: device.resolved)
        }
    }

    func format(_ result: AppControl.TerminateResult) -> CommandOutput { result.output }
}

struct Install: SimUseExecutableCommand {
    static let configuration = CommandConfiguration(
        abstract: AppControlHelp.install, discussion: AppControlHelp.installDiscussion)

    @Argument(help: ArgumentHelp(AppControlHelp.path)) var path: String
    @OptionGroup var device: DeviceOptions
    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }
    var simulatorUDIDForDaemon: String? { device.resolved }
    var daemonAllowsTransientRetry: Bool { false }
    mutating func resolveDeferredArguments() throws { try device.resolve(allowPhysical: true) }
    func daemonArguments(from arguments: [String]) throws -> [String] { AppControl.daemonArguments(from: arguments, path: path) }

    func execute() async throws -> AppControl.InstallResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try AndroidApps.install(path, serial: device.resolved)
        case .iOSDevice:
            return try DeviceApps(udid: device.resolved).install(path)
        case .iOSSim, .none:
            return try IOSSimApps.install(path, udid: device.resolved)
        }
    }

    func format(_ result: AppControl.InstallResult) -> CommandOutput { result.output }
}
