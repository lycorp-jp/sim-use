// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// `launch`, `terminate` and `install` on an iOS Simulator, through simctl.
public enum IOSSimApps {
    @MainActor
    public static func launch(
        _ appId: String, arguments: [String], restart: Bool, udid: String, settle: SettleOptions
    ) async throws -> AppControl.LaunchResult {
        try AppControl.validate(appId: appId)
        let wasRunning = try pid(of: appId, in: snapshotBefore(udid: udid)) != nil
        // simctl accepts them and drops them silently.
        if wasRunning, !restart, !arguments.isEmpty { throw AppControlError.argumentsNeedRestart(appId) }

        let logger = SimUseLogger()
        // The caller's last read, before anything is sent.
        let watch = IOSSimActionSettle.begin(udid: udid, options: settle, wholeScreen: true)
        let output: Data
        do {
            output = try Simctl.run(["launch"] + (restart ? ["--terminate-running-process"] : []) + [udid, appId] + arguments)
        } catch let failure as Simctl.Failure {
            // With --restart, the old process is gone already.
            if let now = BundleIdentifierResolver.appSnapshot(udid: udid) { DaemonDispatch.processTracker.accept(appId, from: now) }
            if failure.code == Simctl.timeoutCode { throw AppControlError.launchUnconfirmed(appId) }
            try requireInstalled(appId, udid: udid)
            throw AppControlError.launchFailed(appId, reason: failure.reason)
        }
        let launched = launchedPid(in: String(decoding: output, as: UTF8.self))
        let wait = LaunchedAppWait(isRunning: { launched.map { BundleIdentifierResolver.executablePath(pid: $0) != nil } ?? true })
        let observation = await watch?.observe(launched: (appId, launched, wait), logger: logger)

        let now = BundleIdentifierResolver.appSnapshot(udid: udid)
        if let now { DaemonDispatch.processTracker.accept(appId, from: now) }
        // Without a screen to wait for, the process can still be starting.
        if watch != nil, let now, let launched, now.appsByPid[launched] != appId { throw AppControlError.exitedAfterLaunch(appId) }
        return AppControl.LaunchResult(
            appId: appId, pid: launched, start: wasRunning ? (restart ? .restarted : .broughtToFront) : .launched, settle: observation,
            otherAppInFront: wait.otherApp)
    }

    public static func terminate(_ appId: String, udid: String) throws -> AppControl.TerminateResult {
        try AppControl.validate(appId: appId)
        do {
            try Simctl.run(["terminate", udid, appId])
        } catch let failure as Simctl.Failure {
            try requireInstalled(appId, udid: udid)
            guard failure.code == ESRCH else { throw AppControlError.terminateFailed(appId, reason: failure.reason) }
            return AppControl.TerminateResult(appId: appId, wasRunning: false)
        }
        if let now = BundleIdentifierResolver.appSnapshot(udid: udid) { DaemonDispatch.processTracker.accept(appId, from: now) }
        return AppControl.TerminateResult(appId: appId, wasRunning: true)
    }

    public static func install(_ path: String, udid: String) throws -> AppControl.InstallResult {
        let file = try AppControl.installFile(path, type: "app", otherType: "apk", otherPlatform: "Android", platform: "An iOS Simulator")
        let info = NSDictionary(contentsOfFile: file + "/Info.plist")
        guard let appId = info?["CFBundleIdentifier"] as? String else {
            throw AppControlError.installFailed(path: path, reason: "It has no Info.plist with a bundle id.", hint: nil)
        }
        let wasRunning = try pid(of: appId, in: snapshotBefore(udid: udid)) != nil
        do {
            try Simctl.run(["install", udid, file], timeout: AppControl.installTimeout)
        } catch let failure as Simctl.Failure {
            throw AppControlError.installFailed(path: path, reason: failure.reason, hint: nil)
        }
        let now = BundleIdentifierResolver.appSnapshot(udid: udid)
        if let now { DaemonDispatch.processTracker.accept(appId, from: now) }
        return AppControl.InstallResult(
            appId: appId, version: info?["CFBundleShortVersionString"] as? String,
            stoppedRunningApp: wasRunning && now?.liveness(ofBundleId: appId) == .dead)
    }

    // MARK: - Helpers

    private static func snapshotBefore(udid: String) throws -> AppSnapshot {
        // The daemon has read the processes for this command already.
        guard let snapshot = DaemonDispatch.lastLivenessSnapshot ?? BundleIdentifierResolver.appSnapshot(udid: udid) else {
            throw CLIError(errorDescription: "Could not read the running apps of \(udid). Nothing was sent. The simulator can be busy or not booted.")
        }
        return snapshot
    }

    private static func pid(of appId: String, in snapshot: AppSnapshot) -> Int? {
        if case .alive(let pid) = snapshot.liveness(ofBundleId: appId) { return pid }
        return nil
    }

    private static func requireInstalled(_ appId: String, udid: String) throws {
        guard let installed = try? Simctl.installedApps(udid: udid), !installed.contains(appId) else { return }
        throw AppControl.notInstalled(appId, installed: installed)
    }

    /// `com.example.app: 91207`
    static func launchedPid(in output: String) -> Int? {
        output.split(separator: "\n").last?.split(separator: " ").last.flatMap { Int($0) }
    }
}

public struct IOSSimLaunchCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "launch", abstract: AppControlHelp.launch, discussion: AppControlHelp.launchDiscussion)

    @Argument(help: ArgumentHelp(AppControlHelp.appId)) public var appId: String
    @Flag(name: .customLong("restart"), help: ArgumentHelp(AppControlHelp.restart)) public var restart = false
    @Argument(parsing: .postTerminator, help: ArgumentHelp(AppControlHelp.arguments)) public var appArguments: [String] = []
    @OptionGroup public var device: DeviceOptions
    @OptionGroup public var settle: SettleOptions
    @OptionGroup public var json: JSONOutputOptions

    public init() {}
    public var jsonOutput: Bool { json.enabled }
    public var simulatorUDIDForDaemon: String? { device.resolved }
    public var daemonAllowsTransientRetry: Bool { false }
    public mutating func resolveDeferredArguments() throws { try device.resolve() }

    public func execute() async throws -> AppControl.LaunchResult {
        try await IOSSimApps.launch(appId, arguments: appArguments, restart: restart, udid: device.resolved, settle: settle)
    }

    public func format(_ result: AppControl.LaunchResult) -> CommandOutput { result.output }
}

public struct IOSSimTerminateCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "terminate", abstract: AppControlHelp.terminate, discussion: AppControlHelp.terminateDiscussion)

    @Argument(help: ArgumentHelp(AppControlHelp.appId)) public var appId: String
    @OptionGroup public var device: DeviceOptions
    @OptionGroup public var json: JSONOutputOptions

    public init() {}
    public var jsonOutput: Bool { json.enabled }
    public var simulatorUDIDForDaemon: String? { device.resolved }
    public var daemonAllowsTransientRetry: Bool { false }
    public mutating func resolveDeferredArguments() throws { try device.resolve() }

    public func execute() async throws -> AppControl.TerminateResult { try IOSSimApps.terminate(appId, udid: device.resolved) }

    public func format(_ result: AppControl.TerminateResult) -> CommandOutput { result.output }
}

public struct IOSSimInstallCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "install", abstract: AppControlHelp.install, discussion: AppControlHelp.installDiscussion)

    @Argument(help: ArgumentHelp(AppControlHelp.path)) public var path: String
    @OptionGroup public var device: DeviceOptions
    @OptionGroup public var json: JSONOutputOptions

    public init() {}
    public var jsonOutput: Bool { json.enabled }
    public var simulatorUDIDForDaemon: String? { device.resolved }
    public var daemonAllowsTransientRetry: Bool { false }
    public mutating func resolveDeferredArguments() throws { try device.resolve() }
    public func daemonArguments(from arguments: [String]) throws -> [String] { AppControl.daemonArguments(from: arguments, path: path) }

    public func execute() async throws -> AppControl.InstallResult { try IOSSimApps.install(path, udid: device.resolved) }

    public func format(_ result: AppControl.InstallResult) -> CommandOutput { result.output }
}
