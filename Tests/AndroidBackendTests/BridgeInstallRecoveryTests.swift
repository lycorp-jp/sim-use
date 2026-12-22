// SPDX-License-Identifier: Apache-2.0
import XCTest
@testable import AndroidBackend

/// `sim-use android init` on a device whose installed bridge was signed
/// with another debug keystore (release build vs. local build) used to
/// stop at a raw `INSTALL_FAILED_UPDATE_INCOMPATIBLE`. These tests pin
/// the recovery: uninstall the old bridge, then install again.
final class BridgeInstallRecoveryTests: XCTestCase {

    func testSignatureMismatchUninstallsThenInstallsAgain() throws {
        let fake = try FakeAdb(firstInstallFailure: "Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: Existing package com.linecorp.simuse.devicebridge signatures do not match newer version; ignoring!]")
        let controller = AndroidDeviceController(adb: fake.adb)

        try controller.installBridge(serial: "emulator-5554", apkPath: "/tmp/bridge.apk", replacingInstalledBridge: true)

        XCTAssertEqual(try fake.calls(), [
            "-s emulator-5554 install -r -g /tmp/bridge.apk",
            "-s emulator-5554 uninstall \(BridgeClient.bridgePackageName)",
            "-s emulator-5554 install -r -g /tmp/bridge.apk",
        ])
    }

    func testVersionDowngradeUninstallsThenInstallsAgain() throws {
        let fake = try FakeAdb(firstInstallFailure: "Failure [INSTALL_FAILED_VERSION_DOWNGRADE: Downgrade detected]")
        let controller = AndroidDeviceController(adb: fake.adb)

        try controller.installBridge(serial: "emulator-5554", apkPath: "/tmp/bridge.apk", replacingInstalledBridge: true)

        XCTAssertEqual(try fake.calls().count, 3)
    }

    func testOtherInstallFailuresAreNotRetried() throws {
        let fake = try FakeAdb(firstInstallFailure: "Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]")
        let controller = AndroidDeviceController(adb: fake.adb)

        XCTAssertThrowsError(
            try controller.installBridge(serial: "emulator-5554", apkPath: "/tmp/bridge.apk", replacingInstalledBridge: true)
        ) { error in
            guard case BridgeError.adbFailure(_, _, let stderr) = error else {
                XCTFail("expected .adbFailure; got \(error)")
                return
            }
            XCTAssertTrue(stderr.contains("INSTALL_FAILED_INSUFFICIENT_STORAGE"), stderr)
        }
        XCTAssertEqual(try fake.calls(), ["-s emulator-5554 install -r -g /tmp/bridge.apk"])
    }

    func testCustomAPKOrPackageNeverUninstalls() throws {
        let fake = try FakeAdb(firstInstallFailure: "Failure [INSTALL_FAILED_VERSION_DOWNGRADE: Downgrade detected]")
        let controller = AndroidDeviceController(adb: fake.adb)

        XCTAssertThrowsError(
            try controller.installBridge(serial: "emulator-5554", apkPath: "/tmp/other.apk", replacingInstalledBridge: false)
        )
        XCTAssertEqual(try fake.calls(), ["-s emulator-5554 install -r -g /tmp/other.apk"])
    }

    func testInitializeDoesNotReplaceForCustomAPKPathOrPackage() throws {
        let apk = FileManager.default.temporaryDirectory.appendingPathComponent("custom-\(UUID().uuidString).apk")
        try Data().write(to: apk)
        defer { try? FileManager.default.removeItem(at: apk) }
        let failure = "Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: signatures do not match]"

        for options in [
            AndroidDeviceController.InitOptions(apkPath: apk.path),
            AndroidDeviceController.InitOptions(apkPath: apk.path, packageName: "com.example.other"),
        ] {
            let fake = try FakeAdb(firstInstallFailure: failure)
            XCTAssertThrowsError(try AndroidDeviceController(adb: fake.adb).initialize(serial: "emulator-5554", options: options))
            XCTAssertEqual(try fake.calls(), ["-s emulator-5554 install -r -g \(apk.path)"])
        }
    }

    func testOnlyBundledAPKUnderTheBridgePackageMayReplace() {
        typealias Options = AndroidDeviceController.InitOptions
        XCTAssertTrue(AndroidDeviceController.mayReplaceInstalledBridge(Options()))
        XCTAssertFalse(AndroidDeviceController.mayReplaceInstalledBridge(Options(packageName: "com.example.other")))
        XCTAssertFalse(AndroidDeviceController.mayReplaceInstalledBridge(Options(apkPath: "/tmp/custom.apk")))
    }

    func testErrorCodeInAPKPathIsNotAFailureMarker() throws {
        XCTAssertFalse(AndroidDeviceController.isReplaceableInstallFailure(
            "adb: failed to install /tmp/INSTALL_FAILED_VERSION_DOWNGRADE/bridge.apk: Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]"
        ))
        XCTAssertTrue(AndroidDeviceController.isReplaceableInstallFailure(
            "adb: failed to install /tmp/bridge.apk: Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: Existing package signatures do not match]"
        ))
    }

    func testCleanInstallDoesNotUninstall() throws {
        let fake = try FakeAdb(firstInstallFailure: nil)
        let controller = AndroidDeviceController(adb: fake.adb)

        try controller.installBridge(serial: "emulator-5554", apkPath: "/tmp/bridge.apk", replacingInstalledBridge: true)

        XCTAssertEqual(try fake.calls(), ["-s emulator-5554 install -r -g /tmp/bridge.apk"])
    }

    // MARK: - Helpers

    /// A script-backed `Adb` that records every invocation and fails the
    /// first `install` with the given message (as real adb does: text on
    /// stdout, exit 1).
    private struct FakeAdb {
        let adb: Adb
        private let log: URL

        init(firstInstallFailure: String?) throws {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("bridge-install-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            log = dir.appendingPathComponent("calls.log")
            let marker = dir.appendingPathComponent("failed-once")
            var body = "#!/bin/sh\necho \"$*\" >> \(Self.shellQuote(log.path))\n"
            if let failure = firstInstallFailure {
                body += """
                if [ "$3" = install ] && [ ! -e \(Self.shellQuote(marker.path)) ]; then
                  touch \(Self.shellQuote(marker.path))
                  echo \(Self.shellQuote(failure))
                  exit 1
                fi

                """
            }
            body += "echo Success\n"
            let script = dir.appendingPathComponent("fake-adb")
            try body.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            adb = Adb(binaryPath: script.path, defaultTimeout: 5)
        }

        func calls() throws -> [String] {
            guard FileManager.default.fileExists(atPath: log.path) else { return [] }
            return try String(contentsOf: log, encoding: .utf8)
                .split(separator: "\n").map(String.init)
        }

        private static func shellQuote(_ s: String) -> String {
            "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
    }
}
