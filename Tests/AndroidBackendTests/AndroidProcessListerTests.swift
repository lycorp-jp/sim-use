// SPDX-License-Identifier: Apache-2.0
import XCTest
@testable import AndroidBackend
@testable import SimUseCore

final class AndroidProcessListerTests: XCTestCase {

    func testResetKeepsTheBridgeInTheReportButNotInTheBaseline() {
        let bridge = BridgeClient.bridgePackageName
        let snapshot = AppSnapshot(appsByPid: [12: "com.example.app", 34: bridge])
        let tracker = ProcessLivenessTracker()
        let report = AndroidAppStateCommand.report(snapshot: snapshot, bundleId: bridge, resetting: tracker)
        XCTAssertTrue(report.didReset)
        XCTAssertEqual(report.query?.state, "running")
        XCTAssertEqual(report.apps.map(\.pid), [12, 34])

        let live = AppSnapshot(appsByPid: [12: "com.example.app"])
        XCTAssertEqual(tracker.evaluate(current: live, now: Date()), [])
        XCTAssertTrue(tracker.pending.isEmpty)

        // An app can exit before the first probe after reset.
        _ = AndroidAppStateCommand.report(snapshot: snapshot, bundleId: nil, resetting: tracker)
        let exits = tracker.evaluate(current: AppSnapshot(appsByPid: [:]), now: Date())
        XCTAssertEqual(exits.map(\.bundleId), ["com.example.app"])
        XCTAssertEqual(exits.first?.kind, .disappeared)
    }

    func testParsesMainAppProcessesAndFiltersNoise() {
        let output = """
        PID NAME
        1234 com.example.app
        1250 com.example.app:pushservice
        567 system_server
        89 com.android.systemui
        901 com.google.android.gms
        112 com.google.android.apps.nexuslauncher
        2 kworker/0:0
        333 com.example.other
        """
        let map = AndroidProcessLister.parse(psOutput: output)
        // Only third-party MAIN app processes survive: sub-processes
        // (":pushservice"), system_server (no dot), system/launcher
        // packages, and kernel threads are all filtered out.
        XCTAssertEqual(map, [1234: "com.example.app", 333: "com.example.other"])
    }

    func testEmptyForSystemOnlyOrBlank() {
        XCTAssertTrue(AndroidProcessLister.parse(psOutput: "PID NAME\n567 system_server").isEmpty)
        XCTAssertTrue(AndroidProcessLister.parse(psOutput: "").isEmpty)
    }

    func testFeedsAppSnapshotLiveness() {
        let map = AndroidProcessLister.parse(psOutput: "1234 com.example.app")
        let snapshot = AppSnapshot(appsByPid: map)
        XCTAssertEqual(snapshot.liveness(ofBundleId: "com.example.app"), .alive(pid: 1234))
        XCTAssertEqual(snapshot.liveness(ofBundleId: "com.absent.app"), .dead)
    }

    func testParsePackageListStripsPrefix() {
        let output = """
        package:com.example.other
        package:com.linecorp.simuse.devicebridge
        """
        XCTAssertEqual(
            AndroidProcessLister.parsePackageList(output),
            ["com.example.other", "com.linecorp.simuse.devicebridge"]
        )
    }

    func testAllowlistKeepsOnlyInstalledThirdPartyAndStripsSystemNoise() {
        // The prefix denylist misses `com.google.process.*` and bare
        // `media.*`; a third-party-package allowlist filters them cleanly.
        let output = """
        PID NAME
        7494 com.example.other
        23830 com.google.process.gapps
        454 media.extractor
        23577 com.linecorp.simuse.devicebridge
        """
        let allow: Set<String> = ["com.example.other", "com.linecorp.simuse.devicebridge"]
        XCTAssertEqual(
            AndroidProcessLister.parse(psOutput: output, installedPackages: allow),
            [7494: "com.example.other", 23577: "com.linecorp.simuse.devicebridge"]
        )
    }

    /// `init` stops the bridge itself, so the daemon's crash check must not
    /// see it. `app-state` can still ask for it.
    func testLivenessSnapshotLeavesOutTheBridge() throws {
        let script = FileManager.default.temporaryDirectory
            .appendingPathComponent("adb-lister-\(UUID().uuidString).sh")
        try """
        #!/bin/sh
        case "$*" in
          *"pm list packages"*) printf 'package:com.example.app\\npackage:com.linecorp.simuse.devicebridge\\n' ;;
          *"ps -A"*) printf 'PID NAME\\n12 com.example.app\\n34 com.linecorp.simuse.devicebridge\\n' ;;
        esac
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        defer { try? FileManager.default.removeItem(at: script) }
        let adb = Adb(binaryPath: script.path)
        let serial = "lister-\(UUID().uuidString)"

        XCTAssertEqual(
            AndroidProcessLister.livenessSnapshot(serial: serial, adb: adb)?.appsByPid,
            [12: "com.example.app"]
        )
        XCTAssertEqual(
            AndroidProcessLister.appSnapshot(serial: serial, adb: adb)?.appsByPid,
            [12: "com.example.app", 34: "com.linecorp.simuse.devicebridge"]
        )
    }
}

final class AndroidHomeTests: XCTestCase {
    func testCachesSuccessAndFailureForThirtySeconds() {
        let home = AndroidHome()
        var calls = 0
        func resolve() -> String? {
            calls += 1
            return calls == 1 ? "priority=0\norg.example.launcher/.Home\n" : nil
        }
        XCTAssertEqual(home.package(at: 0, resolve: resolve), "org.example.launcher")
        XCTAssertEqual(home.package(at: 29, resolve: resolve), "org.example.launcher")
        XCTAssertEqual(calls, 1)
        XCTAssertNil(home.package(at: 30, resolve: resolve))
        XCTAssertNil(home.package(at: 31, resolve: resolve))
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(home.package(at: 60) { "app.new/app.new.Main" }, "app.new")
    }

    func testNoHomeForMissingOrMalformedComponent() {
        for output in ["", "No activity found", "app/", "/.Home", "not a/component", "a/b/c"] {
            XCTAssertNil(AndroidHome().package(at: 0) { output })
        }
    }
}
