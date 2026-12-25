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

    init(processes: String = "", packages: String = "package:/data/app/a==/base.apk=com.example.app\n", activity: String = "com.example.app/.Main", start: String = "Status: ok", startExit: Int = 0, install: String = "echo Success") throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("fake-adb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, text) in ["ps": processes, "packages": packages, "activity": activity, "start": start] {
            try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let script = directory.appendingPathComponent("adb")
        try """
        #!/bin/sh
        cd '\(directory.path)'
        shift 2
        echo "$*" >> log
        case "$*" in
          "shell ps"*) cat ps ;;
          "shell pm list packages -f") cat packages ;;
          "shell pm list packages"*) sed 's/^package:.*=/package:/' packages ;;
          "shell cmd package resolve-activity"*) cat activity ;;
          "shell am start"*) cat start; [ -f ps.started ] && mv ps.started ps; exit \(startExit) ;;
          "shell am force-stop"*) : > ps ;;
          install*) \(install) ;;
        esac
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        adb = Adb(binaryPath: script.path)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func write(_ text: String, to name: String) throws {
        try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    var log: [String] {
        ((try? String(contentsOf: directory.appendingPathComponent("log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func launch(_ package: String = "com.example.app", arguments: [String] = [], restart: Bool = false) async throws -> AppControl.LaunchResult {
        var settle = SettleOptions()
        settle.noWait = true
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
        #expect(start.hasSuffix("-f 0x10200000 -n 'com.example.app/.Main'"))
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

    @Test("an app that is not installed or has no launcher activity is not started")
    func cannotLaunch() async throws {
        let device = try FakeDevice(activity: "No activity found")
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

    @Test("the launcher activity is the last line, and only of this package")
    func launcherActivity() {
        #expect(AndroidApps.launcherActivity(in: "priority=0 isDefault=true\na.b/.Main\n", package: "a.b") == "a.b/.Main")
        #expect(AndroidApps.launcherActivity(in: "android/com.android.internal.app.ResolverActivity", package: "a.b") == nil)
        #expect(AndroidApps.launcherActivity(in: "a.b/.M'; reboot'", package: "a.b") == nil)
    }

    @Test("everything after -- is an argument of the app")
    func parsing() throws {
        let command = try AndroidLaunchCommand.parse(["a.b", "--restart", "--device", "emulator-5554", "--", "-x", "--restart"])
        #expect(command.appArguments == ["-x", "--restart"] && command.restart)
    }
}
