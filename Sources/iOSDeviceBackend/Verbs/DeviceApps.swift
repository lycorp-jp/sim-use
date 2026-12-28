// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import SimUseCore

/// App commands use CoreDevice, not the accessibility or input service.
/// Work record: docs/ai/073-device-app-control/000-plan.md
public struct DeviceApps {
    private let run: ([String]) throws -> Data

    public init(udid: String) {
        run = { try Devicectl.appCommand($0, udid: udid) }
    }

    init(run: @escaping ([String]) throws -> Data) { self.run = run }

    private static let unreadable = DeviceReadError(
        code: "device_unreadable", errorDescription: "Cannot read the device or its apps.",
        hint: "Check the USB cable, unlock the device, trust this Mac and check Developer Mode in Xcode.")

    private struct Reply<T: Decodable>: Decodable { let result: T }

    private func confirmed(_ args: [String]) throws -> Data {
        struct Status: Decodable {
            struct Info: Decodable { let outcome: String }
            let info: Info
        }
        let data = try run(args)
        guard try JSONDecoder().decode(Status.self, from: data).info.outcome == "success" else { throw Self.unreadable }
        return data
    }

    private func request<T: Decodable>(_ args: [String]) throws -> T {
        try JSONDecoder().decode(Reply<T>.self, from: confirmed(args)).result
    }

    private func checkDevice() throws {
        struct Details: Decodable {
            struct Properties: Decodable {
                struct Connection: Decodable { let pairingState: String? }
                let connection: Connection
            }
            let properties: Properties
        }
        do {
            let details = try confirmed(["info", "details"])
            let connection = try DeviceState.connection(details: details)
            guard connection.transport == "wired" else {
                throw DeviceReadError(code: "device_not_wired", errorDescription: "The device is not connected by cable.",
                                      hint: "Connect it with a cable, then run the command again.")
            }
            let reply = try JSONDecoder().decode(Reply<Details>.self, from: details)
            guard reply.result.properties.connection.pairingState == "paired" else {
                throw Self.unreadable
            }
            let state = try DeviceState(details: details, displays: nil, lockState: confirmed(["info", "lockState"]))
            guard !state.isLocked else {
                throw DeviceReadError(code: "device_locked", errorDescription: "The device is locked.",
                                      hint: "Unlock the device by hand, then run the command again.")
            }
        } catch let failure as DeviceReadError { throw failure }
        catch { throw Self.unreadable }
    }

    private struct App: Decodable {
        let bundleIdentifier: String
        let url: URL
    }

    private struct Running: Decodable, Equatable {
        let executable: URL?
        let processIdentifier: Int

        var directory: String? {
            guard let executable, executable.isFileURL else { return nil }
            return DeviceApps.path(executable.deletingLastPathComponent())
        }
    }

    // Compare paths on the device. Resolving symlinks on the Mac would be wrong.
    private static func path(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        return path.hasPrefix("/private/var/") ? String(path.dropFirst(8)) : path
    }

    private func installed() throws -> [String: String] {
        struct List: Decodable { let apps: [App] }
        try checkDevice()
        guard let list: List = try? request(["info", "apps", "--include-all-apps"]), !list.apps.isEmpty else { throw Self.unreadable }
        var ids = [String: String]()
        for app in list.apps {
            guard app.url.isFileURL, app.url.pathExtension == "app", !app.bundleIdentifier.isEmpty,
                  ids.updateValue(app.bundleIdentifier, forKey: Self.path(app.url)) == nil else { throw Self.unreadable }
        }
        return ids
    }

    private func processes() throws -> [Running] {
        struct List: Decodable { let runningProcesses: [Running] }
        guard let list: List = try? request(["info", "processes"]), !list.runningProcesses.isEmpty else { throw Self.unreadable }
        return list.runningProcesses
    }

    public func snapshot() throws -> AppSnapshot {
        let ids = try installed()
        var map = [Int: String]()
        for process in try processes() {
            guard let directory = process.directory, let id = ids[directory] else { continue }
            guard process.processIdentifier > 1, map.updateValue(id, forKey: process.processIdentifier) == nil else { throw Self.unreadable }
        }
        return AppSnapshot(appsByPid: map)
    }

    private func target(_ id: String) throws -> (directory: String, process: Running?) {
        try AppControl.validate(appId: id)
        let ids = try installed()
        let paths = ids.filter { $0.value == id }.keys
        guard let directory = paths.first else { throw AppControlError.notInstalled(id, similar: []) }
        guard paths.count == 1 else { throw Self.unreadable }
        return (directory, try process(in: directory))
    }

    private func process(in directory: String) throws -> Running? {
        let candidates = try processes().filter { $0.directory == directory }
        guard candidates.count <= 1, candidates.allSatisfy({ $0.processIdentifier > 1 }) else { throw Self.unreadable }
        return candidates.first
    }

    private struct ProcessReply: Decodable { let process: Running }

    public func terminate(_ id: String) throws -> AppControl.TerminateResult {
        let target = try target(id)
        guard let old = target.process else { return .init(appId: id, wasRunning: false) }
        guard try process(in: target.directory) == old else {
            throw AppControlError.terminateFailed(id, reason: "The process changed. Nothing was sent. Check `sim-use app-state`.")
        }
        let pid = old.processIdentifier
        let unknown = AppControlError.terminateFailed(id, reason: "The request may have reached the device. Check `sim-use app-state` before you try again.")
        guard let reply: ProcessReply = try? request(["process", "terminate", "--pid", String(pid)]),
              reply.process == old else { throw unknown }
        let end = ContinuousClock.now + .seconds(2)
        repeat {
            guard let list = try? processes() else { throw unknown }
            // A missing executable hides a process from the app list, not from the PID list.
            guard let current = list.first(where: { $0.processIdentifier == pid }) else {
                guard !list.contains(where: { $0.directory == target.directory }) else { throw unknown }
                return .init(appId: id, wasRunning: true)
            }
            if current.directory != nil, current != old { throw unknown }
            HostWait.blockingPoll(seconds: 0.1)
        } while ContinuousClock.now < end
        throw unknown
    }
}

extension DeviceApps {
    public func launch(_ id: String, arguments: [String], restart: Bool) throws -> AppControl.LaunchResult {
        let target = try target(id)
        if target.process != nil, !restart, !arguments.isEmpty { throw AppControlError.argumentsNeedRestart(id) }
        var command = ["process", "launch"]
        if restart { command.append("--terminate-existing") }
        command.append(id)
        if !arguments.isEmpty { command += ["--"] + arguments }
        guard let reply: ProcessReply = try? request(command), reply.process.directory == target.directory,
              reply.process.processIdentifier > 1 else { throw AppControlError.launchUnconfirmed(id) }
        let pid = reply.process.processIdentifier
        let same = target.process?.processIdentifier == pid
        guard !same || (!restart && arguments.isEmpty) else { throw AppControlError.launchUnconfirmed(id) }
        let start: AppControl.LaunchResult.Start = same ? .broughtToFront : (restart && target.process != nil ? .restarted : .launched)
        return .init(appId: id, pid: pid, start: start)
    }

    public func checkLaunch(_ launch: AppControl.LaunchResult) throws {
        guard let pid = launch.pid else { return }
        let unknown = CLIError(errorDescription:
            "Launched \(launch.appId) (pid \(pid)), but its process could not be verified. Check `sim-use ui` before you launch it again.")
        guard let ids = try? installed(), let list = try? processes() else { throw unknown }
        guard let process = list.first(where: { $0.processIdentifier == pid }) else {
            throw AppControlError.exitedAfterLaunch(launch.appId)
        }
        guard let directory = process.directory, let id = ids[directory] else { throw unknown }
        guard id == launch.appId else { throw AppControlError.exitedAfterLaunch(launch.appId) }
    }

    public func install(_ path: String) throws -> AppControl.InstallResult {
        struct Installation: Decodable {
            struct Installed: Decodable { let bundleID: String }
            let installedApplications: [Installed]
        }
        let file = try AppControl.installFile(path, type: "app", otherType: "apk", otherPlatform: "Android", platform: "An iPhone or iPad")
        let info = NSDictionary(contentsOfFile: file + "/Info.plist")
        guard let id = info?["CFBundleIdentifier"] as? String else {
            throw AppControlError.installFailed(path: path, reason: "It has no Info.plist with a bundle id.", hint: nil)
        }
        try AppControl.validate(appId: id)
        let before = try snapshot()
        guard let reply: Installation = try? request(["install", "app", file]), reply.installedApplications.contains(where: { $0.bundleID == id }) else {
            throw AppControlError.installFailed(path: path, reason: "The installation was not confirmed.",
                hint: "Check the installed version on the device first. Use a device build signed for this device.")
        }
        var stopped = false
        if case .alive(let pid) = before.liveness(ofBundleId: id), let current = try? processes() {
            stopped = !current.contains { $0.processIdentifier == pid }
        }
        return .init(appId: id, version: info?["CFBundleShortVersionString"] as? String, stoppedRunningApp: stopped)
    }
}
