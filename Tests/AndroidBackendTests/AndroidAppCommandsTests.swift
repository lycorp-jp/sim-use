// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore
import Testing
@testable import AndroidBackend

/// An adb whose answers are files, so that a command can change them.
private final class FakeDevice {
    let directory: URL
    let adb: Adb

    /// One entry of `cmd package query-activities`, shortened.
    static func activity(_ name: String = "com.example.Main", package: String = "com.example.app", process: String? = nil) -> String {
        """
          Activity #0:
            priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=false
            ActivityInfo:
              name=\(name)
              packageName=\(package)
              \(process.map { "processName=\($0)" } ?? "labelRes=0x0")
              enabled=true exported=true directBootAware=false
              ApplicationInfo:
                name=com.example.Application
                packageName=\(package)
                processName=\(package)

        """
    }

    init(processes: String = "", packages: String = "package:/data/app/a==/base.apk=com.example.app\n", activity: String = FakeDevice.activity(), start: String = "Status: ok", startExit: Int = 0, install: String = "echo Success") throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("fake-adb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, text) in ["ps": processes, "packages": packages, "activity": activity, "start": start] {
            try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let script = directory.appendingPathComponent("adb")
        let text = """
        #!/bin/sh
        cd '\(directory.path)'
        shift 2
        echo "$*" >> log
        case "$*" in
          "shell ps"*) cat ps ;;
          "shell pm list packages -f") cat packages ;;
          "shell pm list packages"*) sed 's/^package:.*=/package:/' packages ;;
          "shell cmd package query-activities"*) cat activity ;;
          "shell am start"*) cat start; [ -f ps.started ] && mv ps.started ps; exit \(startExit) ;;
          "shell am force-stop"*) : > ps ;;
          install*) \(install) ;;
        esac
        """
        // Another process writes the file. When this process writes it, a child
        // that a parallel test starts can inherit the open file, and Linux then
        // refuses to run the script ("Text file busy").
        let writer = try Process.run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", #"printf '%s\n' "$1" > "$2" && chmod 755 "$2""#, "sh", text, script.path])
        writer.waitUntilExit()
        try #require(writer.terminationStatus == 0)
        adb = Adb(binaryPath: script.path)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func write(_ text: String, to name: String) throws {
        try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    var log: [String] {
        ((try? String(contentsOf: directory.appendingPathComponent("log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func launch(_ package: String = "com.example.app", arguments: [String] = [], restart: Bool = false, noWait: Bool = true) async throws -> AppControl.LaunchResult {
        var settle = SettleOptions()
        settle.noWait = noWait
        return try await AndroidApps.launch(package, arguments: arguments, restart: restart, serial: "fake-\(directory.lastPathComponent)", settle: settle, adb: adb)
    }
}

@Suite("Android app commands")
struct AndroidAppCommandsTests {
    @Test("a launch uses the intent of the home screen and reports the new process")
    func launch() async throws {
        let device = try FakeDevice()
        try device.write("PID NAME\n42 com.example.app\n43 com.example.app:push\n", to: "ps.started")
        let result = try await device.launch()
        #expect(result.start == .launched && result.pid == 42)
        let start = try #require(device.log.first { $0.contains("am start") })
        #expect(start.hasSuffix("-f 0x10200000 -n 'com.example.app/com.example.Main'"))
    }

    @Test("a running app comes to the front, and only --restart stops it")
    func running() async throws {
        let device = try FakeDevice(processes: "42 com.example.app\n")
        #expect(try await device.launch().start == .broughtToFront)
        #expect(!device.log.contains { $0.contains(" -S ") })
        #expect(try await device.launch(restart: true).start == .restarted)
        #expect(device.log.contains { $0.contains(" -S ") })
    }

    @Test("launch arguments are refused before anything is sent")
    func arguments() async throws {
        let device = try FakeDevice()
        await #expect(throws: AppControlError.argumentsUnsupported) { try await device.launch(arguments: ["-x"]) }
        #expect(device.log.isEmpty)
    }

    @Test("`am start` that fails is an error, also with exit code 0", arguments: [0, 1])
    func startFails(exit: Int) async throws {
        let device = try FakeDevice(start: "Starting: Intent { }\nError type 3\nError: Activity class {x} does not exist.", startExit: exit)
        await #expect(throws: AppControlError.launchFailed("com.example.app", reason: "Error: Activity class {x} does not exist.")) {
            try await device.launch()
        }
    }

    @Test("a launch that Android does not confirm in time has an unknown result")
    func startTimesOut() async throws {
        let device = try FakeDevice(processes: "42 com.example.app\n", start: "Status: timeout\nComplete")
        await #expect(throws: AppControlError.launchUnconfirmed("com.example.app")) { try await device.launch() }
        let warning = "Warning: Activity not started, intent has been delivered to currently running top-most instance.\nStatus: ok\nComplete"
        #expect(try await FakeDevice(processes: "42 com.example.app\n", start: warning).launch().start == .broughtToFront)
    }

    @Test("an activity with its own process is running without the main process")
    func otherProcess() async throws {
        let device = try FakeDevice(activity: FakeDevice.activity(process: "com.example.app:ui"))
        try device.write("43 com.example.app:ui\n", to: "ps.started")
        let result = try await device.launch(noWait: false)
        #expect(result.start == .launched && result.pid == 43)
        #expect(try await device.launch().start == .broughtToFront)
        #expect(try AndroidApps.terminate("com.example.app", serial: "fake", adb: device.adb).wasRunning)
    }

    @Test("terminate finds a process with a name of its own")
    func terminateOtherName() throws {
        let device = try FakeDevice(processes: "43 org.other.name\n", activity: FakeDevice.activity(process: "org.other.name"))
        #expect(try AndroidApps.terminate("com.example.app", serial: "fake", adb: device.adb).wasRunning)
    }

    @Test("a service that still runs does not hide that the launched process is gone")
    func onlyServiceLeft() async throws {
        let device = try FakeDevice()
        try device.write("44 com.example.app:push\n", to: "ps.started")
        await #expect(throws: AppControlError.exitedAfterLaunch("com.example.app")) { try await device.launch(noWait: false) }
    }

    @Test("an app that is not installed or has no launcher activity is not started")
    func cannotLaunch() async throws {
        let device = try FakeDevice(activity: "No activities found")
        await #expect(throws: AppControlError.notInstalled("com.example.ap", similar: ["com.example.app"])) { try await device.launch("com.example.ap") }
        await #expect(throws: AppControlError.launchFailed("com.example.app", reason: "It has no activity that the home screen can open.")) {
            try await device.launch()
        }
        #expect(!device.log.contains { $0.contains("am start") })
    }

    @Test("terminate tells whether the app was running")
    func terminate() throws {
        let device = try FakeDevice(processes: "42 com.example.app\n")
        #expect(try AndroidApps.terminate("com.example.app", serial: "fake", adb: device.adb).wasRunning)
        #expect(try !AndroidApps.terminate("com.example.app", serial: "fake", adb: device.adb).wasRunning)
        #expect(throws: AppControlError.self) { try AndroidApps.terminate("com.none", serial: "fake", adb: device.adb) }
    }

    @Test("install finds the package by its new path, and tells that it stopped the app")
    func install() throws {
        let device = try FakeDevice(
            processes: "42 com.example.app\n50 com.other\n",
            packages: "package:/data/app/a==/base.apk=com.example.app\npackage:/data/app/o/base.apk=com.other\n",
            install: "sed 's,/a==/,/b==/,' packages > p; mv p packages; echo '50 com.other' > ps")
        let apk = device.directory.appendingPathComponent("x.apk").path
        try Data().write(to: URL(fileURLWithPath: apk))
        let result = try AndroidApps.install(apk, serial: "fake", adb: device.adb)
        #expect(result.appId == "com.example.app" && result.stoppedRunningApp)
        // Permissions stay with the user, as on a real installation.
        #expect(device.log.contains("install -r -t \(apk)"))
    }

    @Test("an installation that fails gives the reason of the device")
    func installFails() throws {
        let text = "adb: failed to install x.apk: Failure [INSTALL_FAILED_VERSION_DOWNGRADE: Downgrade detected]"
        let device = try FakeDevice(install: "echo '\(text)' >&2; exit 1")
        let apk = device.directory.appendingPathComponent("x.apk").path
        try Data().write(to: URL(fileURLWithPath: apk))
        let error = #expect(throws: AppControlError.self) { try AndroidApps.install(apk, serial: "fake", adb: device.adb) }
        #expect(error?.errorDescription?.hasSuffix(" INSTALL_FAILED_VERSION_DOWNGRADE: Downgrade detected") == true)
        #expect(error?.hint?.contains("together with its data") == true)
        #expect(AndroidApps.installHint(for: "INSTALL_PARSE_FAILED_NO_CERTIFICATES") == nil)
    }

    @Test("the launcher activity is the first of the app, with the process that it declares")
    func launcherActivity() {
        let two = "2 activities found:\n" + FakeDevice.activity("a.Main", package: "a.b") + FakeDevice.activity("leak.Main", package: "a.b", process: "a.b:leak")
        #expect(AndroidApps.launcherActivity(in: two, package: "a.b").map { [$0.component, $0.process] } == ["a.b/a.Main", "a.b"])
        #expect(AndroidApps.launcherActivity(in: FakeDevice.activity(package: "a.b", process: "x.y"), package: "a.b")?.process == "x.y")
        #expect(AndroidApps.launcherActivity(in: FakeDevice.activity("M'; reboot'", package: "a.b"), package: "a.b") == nil)
        #expect(AndroidApps.launcherActivity(in: "No activities found", package: "a.b") == nil)
    }

    @Test("everything after -- is an argument of the app")
    func parsing() throws {
        let command = try AndroidLaunchCommand.parse(["a.b", "--restart", "--device", "emulator-5554", "--", "-x", "--restart"])
        #expect(command.appArguments == ["-x", "--restart"] && command.restart)
    }
}
