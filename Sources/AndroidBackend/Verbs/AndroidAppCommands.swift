// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// `launch`, `terminate` and `install` on Android, through adb.
public enum AndroidApps {
    public static func launch(
        _ package: String, arguments: [String], restart: Bool, serial: String, settle: SettleOptions, adb: Adb = Adb()
    ) async throws -> AppControl.LaunchResult {
        guard arguments.isEmpty else { throw AppControlError.argumentsUnsupported }
        try AppControl.validate(appId: package)
        try requireInstalled(package, serial: serial, adb: adb)
        let wasRunning = try pid(of: package, serial: serial, adb: adb) != nil
        let resolved = try adb.shell(serial: serial, args: [
            "cmd", "package", "resolve-activity", "--brief", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER", package,
        ])
        guard let activity = launcherActivity(in: resolved.stdout, package: package) else {
            throw AppControlError.launchFailed(package, reason: "It has no activity that the home screen can open.")
        }

        // The caller's last read, before anything is sent.
        let watch = AndroidActionSettle.begin(udid: serial, options: settle, wholeScreen: true)
        do {
            // The intent and the flags of the home screen: an app that runs
            // comes to the front as it was, without another activity.
            let started = try adb.run(args: [
                "-s", serial, "shell", "am", "start", "-W", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER",
                "-f", "0x10200000",
            ] + (restart ? ["-S"] : []) + ["-n", "'\(activity)'"], timeout: 30)
            // `am start` can fail with exit code 0.
            if let reason = startError(in: started.stdout + "\n" + started.stderr) { throw AppControlError.launchFailed(package, reason: reason) }
        } catch BridgeError.adbFailure(_, _, let stderr) {
            throw AppControlError.launchFailed(package, reason: startError(in: stderr) ?? stderr)
        }
        let launched = try? pid(of: package, serial: serial, adb: adb)
        let observation = await watch?.observe()

        accept(package, serial: serial, adb: adb)
        if watch != nil, let now = try? AndroidProcessLister.pids(of: package, serial: serial, adb: adb),
           now.isEmpty || launched.map({ !now.contains($0) }) == true {
            throw AppControlError.exitedAfterLaunch(package)
        }
        return AppControl.LaunchResult(
            appId: package, pid: launched, start: wasRunning ? (restart ? .restarted : .broughtToFront) : .launched, settle: observation)
    }

    public static func terminate(_ package: String, serial: String, adb: Adb = Adb()) throws -> AppControl.TerminateResult {
        try AppControl.validate(appId: package)
        // `am force-stop` accepts any name.
        try requireInstalled(package, serial: serial, adb: adb)
        let wasRunning = try pid(of: package, serial: serial, adb: adb) != nil
        // Also without a main process: its services can run in another one.
        try adb.shell(serial: serial, args: ["am", "force-stop", package])
        if wasRunning, try pid(of: package, serial: serial, adb: adb) != nil {
            throw AppControlError.terminateFailed(package, reason: "Its process is still running after `am force-stop`.")
        }
        accept(package, serial: serial, adb: adb)
        return AppControl.TerminateResult(appId: package, wasRunning: wasRunning)
    }

    public static func install(_ path: String, serial: String, adb: Adb = Adb()) throws -> AppControl.InstallResult {
        let file = try AppControl.installFile(path, type: "apk", otherType: "app", otherPlatform: "an iOS Simulator", platform: "Android")
        let before = try packagePaths(serial: serial, adb: adb)
        let running = try AndroidProcessLister.allProcesses(serial: serial, adb: adb)
        do {
            try adb.install(
                serial: serial, apkPath: file, reinstall: true, grantPermissions: false, allowTestOnly: true, timeout: AppControl.installTimeout)
        } catch BridgeError.adbFailure(_, _, let stderr) {
            let reason = installFailure(in: stderr)
            throw AppControlError.installFailed(path: path, reason: reason, hint: installHint(for: reason))
        }
        AndroidProcessLister.forgetPackages(serial: serial)
        // adb does not name the package. Each installation gets a new directory, so the changed path shows it.
        let changed = (try? packagePaths(serial: serial, adb: adb))?.filter { before[$0.key] != $0.value }.map(\.key) ?? []
        guard changed.count == 1, let package = changed.first else { return AppControl.InstallResult(appId: nil, stoppedRunningApp: false) }
        accept(package, serial: serial, adb: adb)
        let old = Set(running.filter { $0.value == package }.keys)
        let now = try? AndroidProcessLister.pids(of: package, serial: serial, adb: adb)
        return AppControl.InstallResult(appId: package, stoppedRunningApp: !old.isEmpty && now.map(old.isDisjoint) == true)
    }

    // MARK: - Helpers

    private static func pid(of package: String, serial: String, adb: Adb) throws -> Int? {
        try AndroidProcessLister.pids(of: package, serial: serial, adb: adb).min()
    }

    /// The same reader as the crash detection, so both know the same apps.
    private static func accept(_ package: String, serial: String, adb: Adb) {
        guard let now = AndroidProcessLister.livenessSnapshot(serial: serial, adb: adb) else { return }
        DaemonDispatch.processTracker.accept(package, from: now)
    }

    private static func requireInstalled(_ package: String, serial: String, adb: Adb) throws {
        let installed = AndroidProcessLister.parsePackageList(try adb.shell(serial: serial, args: ["pm", "list", "packages"]).stdout)
        guard installed.contains(package) else { throw AppControl.notInstalled(package, installed: installed) }
    }

    private static func packagePaths(serial: String, adb: Adb) throws -> [String: String] {
        parsePackagePaths(try adb.shell(serial: serial, args: ["pm", "list", "packages", "-f"]).stdout)
    }

    /// `package:/data/app/~~a==/com.example-b==/base.apk=com.example`
    static func parsePackagePaths(_ output: String) -> [String: String] {
        var paths: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) where line.hasPrefix("package:") {
            guard let separator = line.lastIndex(of: "=") else { continue }
            paths[String(line[line.index(after: separator)...])] = String(line[..<separator].dropFirst("package:".count))
        }
        return paths
    }

    /// The last line is `com.example/.MainActivity`, or `No activity found`.
    static func launcherActivity(in output: String, package: String) -> String? {
        output.split(whereSeparator: \.isNewline).last
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .flatMap { $0.hasPrefix(package + "/") && !$0.contains("'") ? $0 : nil }
    }

    static func startError(in output: String) -> String? {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        // `Error type 3` comes first, and the next line tells the cause.
        return lines.first { $0.hasPrefix("Error:") || $0.contains("Exception:") } ?? lines.first { $0.hasPrefix("Error") }
    }

    /// `adb: failed to install a.apk: Failure [INSTALL_FAILED_X: text]`
    static func installFailure(in output: String) -> String {
        guard let start = output.range(of: "Failure [") else { return output.trimmingCharacters(in: .whitespacesAndNewlines) }
        let rest = output[start.upperBound...]
        return String(rest[..<(rest.lastIndex(of: "]") ?? rest.endIndex)])
    }

    static func installHint(for reason: String) -> String? {
        guard ["INSTALL_FAILED_UPDATE_INCOMPATIBLE", "INSTALL_FAILED_VERSION_DOWNGRADE"].contains(where: reason.contains) else { return nil }
        return "The installed version blocks this one. `adb uninstall <package>` removes it together with its data."
    }
}

public struct AndroidLaunchCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "launch", abstract: AppControlHelp.launch, discussion: AppControlHelp.launchDiscussion)

    @Argument(help: ArgumentHelp(AppControlHelp.appId)) public var appId: String
    @Flag(name: .customLong("restart"), help: ArgumentHelp(AppControlHelp.restart)) public var restart = false
    @Argument(parsing: .postTerminator, help: ArgumentHelp(AppControlHelp.arguments)) public var appArguments: [String] = []
    @OptionGroup public var device: AndroidDeviceOptions
    @OptionGroup public var settle: SettleOptions
    @OptionGroup public var json: JSONOutputOptions

    public init() {}
    public var jsonOutput: Bool { json.enabled }
    public var simulatorUDIDForDaemon: String? { device.resolved }
    public var daemonAllowsTransientRetry: Bool { false }
    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
        try AndroidCommandDeviceValidation.requireAndroid(serial: device.resolved, verb: "launch")
    }

    public func execute() async throws -> AppControl.LaunchResult {
        try await AndroidApps.launch(appId, arguments: appArguments, restart: restart, serial: device.resolved, settle: settle)
    }

    public func format(_ result: AppControl.LaunchResult) -> CommandOutput { result.output }
}

public struct AndroidTerminateCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "terminate", abstract: AppControlHelp.terminate, discussion: AppControlHelp.terminateDiscussion)

    @Argument(help: ArgumentHelp(AppControlHelp.appId)) public var appId: String
    @OptionGroup public var device: AndroidDeviceOptions
    @OptionGroup public var json: JSONOutputOptions

    public init() {}
    public var jsonOutput: Bool { json.enabled }
    public var simulatorUDIDForDaemon: String? { device.resolved }
    public var daemonAllowsTransientRetry: Bool { false }
    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
        try AndroidCommandDeviceValidation.requireAndroid(serial: device.resolved, verb: "terminate")
    }

    public func execute() async throws -> AppControl.TerminateResult { try AndroidApps.terminate(appId, serial: device.resolved) }

    public func format(_ result: AppControl.TerminateResult) -> CommandOutput { result.output }
}

public struct AndroidInstallCommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "install", abstract: AppControlHelp.install, discussion: AppControlHelp.installDiscussion)

    @Argument(help: ArgumentHelp(AppControlHelp.path)) public var path: String
    @OptionGroup public var device: AndroidDeviceOptions
    @OptionGroup public var json: JSONOutputOptions

    public init() {}
    public var jsonOutput: Bool { json.enabled }
    public var simulatorUDIDForDaemon: String? { device.resolved }
    public var daemonAllowsTransientRetry: Bool { false }
    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
        try AndroidCommandDeviceValidation.requireAndroid(serial: device.resolved, verb: "install")
    }
    public func daemonArguments(from arguments: [String]) throws -> [String] { AppControl.daemonArguments(from: arguments, path: path) }

    public func execute() async throws -> AppControl.InstallResult { try AndroidApps.install(path, serial: device.resolved) }

    public func format(_ result: AppControl.InstallResult) -> CommandOutput { result.output }
}
