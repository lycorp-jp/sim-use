// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import SimUseCore

@Suite("App control")
struct AppControlTests {
    @Test("an id with anything that a shell reads is refused", arguments: ["", "a;b", "a b", "$(x)", "-n", "a'b", "a\nb", "名前"])
    func refusedIds(id: String) {
        #expect(throws: AppControlError.invalidId(id)) { try AppControl.validate(appId: id) }
    }

    @Test("bundle ids and package names pass", arguments: ["com.example.app", "com.example.my_app", "dev.x.App-2"])
    func acceptedIds(id: String) throws {
        try AppControl.validate(appId: id)
    }

    @Test("a wrong id gets the ids that were probably meant")
    func similar() {
        let installed = ["com.example.app", "com.apple.mobilesafari", "org.other.thing"]
        #expect(AppControl.notInstalled("com.example.ap", installed: installed).hint?.contains("com.example.app.") == true)
        #expect(AppControl.similar(to: "com.apple.safari", in: installed) == ["com.apple.mobilesafari"])
        #expect(AppControl.similar(to: "net.unknown.name", in: installed).isEmpty)
        // A short last part is in too many ids.
        #expect(AppControl.similar(to: "net.unknown.app", in: installed).isEmpty)
    }

    @Test("the daemon gets the absolute path of the file, and nothing else changes")
    func daemonArguments() {
        let directory = FileManager.default.currentDirectoryPath
        #expect(AppControl.daemonArguments(from: ["install", "a/b.app", "--json"], path: "a/b.app") == ["install", "\(directory)/a/b.app", "--json"])
        #expect(AppControl.daemonArguments(from: ["install", "install"], path: "install") == ["install", "\(directory)/install"])
        #expect(AppControl.daemonArguments(from: ["install", "/x/y.apk"], path: "/x/y.apk") == ["install", "/x/y.apk"])
    }

    @Test("a missing file and a file for the other platform are different errors")
    func installFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let apk = directory.appendingPathComponent("x.apk").path
        func check(_ path: String) throws -> String {
            try AppControl.installFile(path, type: "app", otherType: "apk", otherPlatform: "Android", platform: "An iOS Simulator")
        }
        #expect(throws: AppControlError.installFailed(path: apk, reason: "No such file.", hint: nil)) { try check(apk) }
        try Data().write(to: URL(fileURLWithPath: apk))
        #expect(throws: AppControlError.installFailed(
            path: apk, reason: "An iOS Simulator needs a .app file.", hint: "A .apk file is for Android. Select the target with --device.")) { try check(apk) }
    }

    @Test("the first line tells a new process from an app that only came to the front")
    func output() {
        func text(_ start: AppControl.LaunchResult.Start) -> String { AppControl.LaunchResult(appId: "a.b", pid: 7, start: start).output.stdout }
        #expect(text(.launched) == "✓ Launched a.b (pid 7)\n")
        #expect(text(.restarted) == "✓ Restarted a.b (pid 7)\n")
        #expect(text(.broughtToFront) == "✓ a.b (pid 7) was already running and is in front now\n")
        #expect(AppControl.TerminateResult(appId: "a.b", wasRunning: false).output.stdout == "✓ a.b was not running\n")
        #expect(AppControl.InstallResult(appId: "a.b", version: "1.2", stoppedRunningApp: true).output.stdout == """
            ✓ Installed a.b 1.2
            The app was running and the installation stopped it.
            Not launched: run `sim-use launch a.b`.

            """)
        #expect(AppControl.InstallResult(appId: nil, stoppedRunningApp: false).output.stdout == "✓ Installed\n")
    }
}
