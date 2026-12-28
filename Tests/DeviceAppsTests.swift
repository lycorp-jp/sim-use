// SPDX-License-Identifier: Apache-2.0
@testable import iOSDeviceBackend
import Foundation
import SimUseCore
import Testing

@Suite("App control on physical devices")
struct DeviceAppsTests {
    @Test("Match the full bundle directory, not a name, a prefix or an extension")
    func match() throws {
        let device = Device()
        let snapshot = try device.apps.snapshot()
        #expect(snapshot.appsByPid == [21: "a.b"])
        #expect(device.calls.contains(["info", "apps", "--include-all-apps"]))
    }

    @Test("A failed process read never means not running")
    func missing() throws {
        let device = Device()
        device.processes = ["{}"]
        #expect(throws: DeviceReadError.self) { try device.apps.terminate("a.b") }
        #expect(device.changes.isEmpty)
    }

    @Test("A PID replacement cancels termination before sending")
    func replacement() throws {
        let device = Device()
        device.processes = [Device.running, Device.running.replacingOccurrences(of: "21", with: "31")]
        #expect(throws: AppControlError.self) { try device.apps.terminate("a.b") }
        #expect(device.changes.isEmpty)
    }

    @Test("An absent process succeeds but a missing app does not")
    func stopped() throws {
        let device = Device()
        device.processes = [Device.stopped]
        #expect(try !device.apps.terminate("a.b").wasRunning)
        #expect(throws: AppControlError.notInstalled("c.d", similar: [])) { try device.apps.terminate("c.d") }
        #expect(device.changes.isEmpty)
    }

    @Test("A restart passes arguments exactly once, after the terminator")
    func restart() throws {
        let device = Device()
        let args = ["--device", "other", "--"]
        #expect(throws: AppControlError.argumentsNeedRestart("a.b")) { try device.apps.launch("a.b", arguments: args, restart: false) }
        let result = try device.apps.launch("a.b", arguments: args, restart: true)
        #expect(result.start == .restarted && result.pid == 32)
        #expect(device.changes == [["process", "launch", "--terminate-existing", "a.b", "--"] + args])
    }

    @Test("An unconfirmed launch must not be sent again")
    func uncertain() throws {
        let device = Device()
        device.launchPID = 21
        #expect(throws: AppControlError.launchUnconfirmed("a.b")) { try device.apps.launch("a.b", arguments: [], restart: true) }
        #expect(device.changes.count == 1)
    }

    @Test("Stop only one process and confirm the exit")
    func terminate() throws {
        let device = Device()
        device.processes = [Device.running, Device.running, Device.stopped]
        #expect(try device.apps.terminate("a.b").wasRunning)
        #expect(device.changes == [["process", "terminate", "--pid", "21"]])
    }

    @Test("Install identifies an update that stopped a running app")
    func install() throws {
        let device = Device()
        device.processes = [Device.running, Device.stopped]
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("Test \(UUID()).app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        let plist = ["CFBundleIdentifier": "a.b", "CFBundleShortVersionString": "1.2"]
        try PropertyListEncoder().encode(plist).write(to: app.appendingPathComponent("Info.plist"))
        let result = try device.apps.install(app.path)
        #expect(result.appId == "a.b" && result.version == "1.2" && result.stoppedRunningApp)
        #expect(device.changes == [["install", "app", app.path]])
    }

    @Test("A locked, wireless or untrusted device refuses before launch", arguments: [
        ("locked", "device_locked"), ("wireless", "device_not_wired"), ("unpaired", "device_unreadable"),
        ("badLock", "device_unreadable"), ("disconnected", "device_unreadable"), ("empty", "device_unreadable"),
    ])
    func refusal(state: String, code: String) throws {
        let device = Device()
        device.state = state
        if state == "empty" { device.processes = [#"{"runningProcesses":[]}"#] }
        do {
            _ = try device.apps.launch("a.b", arguments: [], restart: true)
            Issue.record("Unexpected launch")
        } catch let error as DeviceReadError {
            #expect(error.code == code)
            #expect(error.hint != nil)
        }
        #expect(device.changes.isEmpty)
    }

    @Test("A PID without an executable is not evidence of a crash")
    func launchIdentityUnknown() throws {
        let device = Device()
        device.processes = [Device.stopped, #"{"runningProcesses":[{"processIdentifier":32}]}"#]
        let result = try device.apps.launch("a.b", arguments: [], restart: false)
        #expect(throws: CLIError.self) { try device.apps.checkLaunch(result) }
        #expect(device.changes.count == 1)
    }

    @Test("A PID without an executable is not evidence of termination")
    func terminationIdentityUnknown() throws {
        let device = Device()
        device.processes = [Device.running, Device.running, #"{"runningProcesses":[{"processIdentifier":21}]}"#]
        #expect(throws: AppControlError.self) { try device.apps.terminate("a.b") }
        #expect(device.changes.count == 1)
    }

    @Test("Check the launched PID even when some other process has no executable")
    func checkLaunch() throws {
        let device = Device()
        device.processes = [Device.stopped, Device.running.replacingOccurrences(of: "21", with: "32"), Device.stopped]
        let result = try device.apps.launch("a.b", arguments: [], restart: false)
        try device.apps.checkLaunch(result)
        #expect(throws: AppControlError.exitedAfterLaunch("a.b")) { try device.apps.checkLaunch(result) }
        #expect(device.changes.count == 1)
    }

    @Test("A late exit can be confirmed by another read, not another signal")
    func lateExit() throws {
        let device = Device()
        device.processes = [Device.running, Device.running, #"{"runningProcesses":[{"processIdentifier":21}]}"#, Device.stopped]
        #expect(try device.apps.terminate("a.b").wasRunning)
        #expect(device.processes.count == 1)
        #expect(device.changes.count == 1)
    }

    @Test("A lost reply after termination must not cause a second send")
    func lostReply() throws {
        let device = Device()
        device.state = "lostReply"
        #expect(throws: AppControlError.self) { try device.apps.terminate("a.b") }
        #expect(device.changes.count == 1)
    }

    @Test("Ambiguous app processes cannot be stopped")
    func ambiguous() throws {
        let device = Device()
        device.processes = [Device.running.replacingOccurrences(of: "/D/", with: "/A/")]
        #expect(throws: DeviceReadError.self) { try device.apps.terminate("a.b") }
        #expect(device.changes.isEmpty)
    }

    private final class Device {
        var state = "ready"
        var launchPID = 32
        static let running = #"{"runningProcesses":[{"executable":"file:///private/var/A/B%20C.app/Main","processIdentifier":21},{"executable":"file:///var/A/B%20C.app/PlugIns/X.appex/X","processIdentifier":22},{"executable":"file:///var/D/B%20C.app/Main","processIdentifier":23},{"processIdentifier":24}]}"#
        static let stopped = #"{"runningProcesses":[{"executable":"file:///sbin/launchd","processIdentifier":1}]}"#
        var processes = [running]
        var calls = [[String]]()
        var changes: [[String]] { calls.filter { $0.first != "info" } }
        var apps: DeviceApps { DeviceApps(run: run) }

        func run(_ args: [String]) throws -> Data {
            calls.append(args)
            let result: String
            switch args[1] {
            case "details": result = #"{"properties":{"connection":{"transportType":"wired","pairingState":"paired"},"hardware":{"deviceType":"iPad"},"software":{"osVersionNumber":{"stringValue":"26.7.4"}}}}"#
            case "lockState": result = #"{"passcodeRequired":false}"#
            case "apps": result = #"{"apps":[{"bundleIdentifier":"a.b","url":"file:///var/A/B%20C.app/"}]}"#
            case "processes": result = processes.count > 1 ? processes.removeFirst() : processes[0]
            case "launch": result = #"{"process":{"processIdentifier":\#(launchPID),"executable":"file:///var/A/B%20C.app/Main"}}"#
            case "terminate": result = #"{"process":{"processIdentifier":21,"executable":"file:///private/var/A/B%20C.app/Main"}}"#
            case "app": result = #"{"installedApplications":[{"bundleID":"a.b"}]}"#
            default: throw CocoaError(.fileReadUnknown)
            }
            if state == "disconnected" || (state == "lostReply" && args.first == "process") { throw CocoaError(.fileReadUnknown) }
            var json = #"{"info":{"outcome":"success"},"result":\#(result)}"#
            if state == "wireless" { json = json.replacingOccurrences(of: "wired", with: "localNetwork") }
            if state == "unpaired" { json = json.replacingOccurrences(of: "paired", with: "unpaired") }
            if state == "locked" { json = json.replacingOccurrences(of: "false", with: "true") }
            if state == "badLock", args.last == "lockState" { json = json.replacingOccurrences(of: "success", with: "failed") }
            return Data(json.utf8)
        }
    }
}
