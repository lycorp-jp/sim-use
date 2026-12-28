// SPDX-License-Identifier: Apache-2.0
import Foundation
#if canImport(FoundationNetworking)
// URLSession / URLRequest / HTTPURLResponse live in a separate module in
// swift-corelibs-foundation; on Apple platforms this import does not exist.
import FoundationNetworking
#endif
import SimUseCore

/// High-level Android backend operations: describe-ui, devices listing,
/// `android init` bootstrap. Wraps `Adb` + `BridgeClient` and exposes a
/// surface the SimUse CLI commands consume directly.
public final class AndroidDeviceController {
    public let adb: Adb

    public init(adb: Adb = Adb()) {
        self.adb = adb
    }

    public func listDevices() throws -> [Adb.Device] {
        try adb.devices()
    }

    /// Same enumeration as `listDevices` but reshaped into the unified
    /// `Device` model that the top-level `sim-use devices` verb emits.
    /// The display name prefers `model` over `product` because that's
    /// closer to what users recognise (`Pixel 7` vs `panther`).
    ///
    /// `adb devices` already filters its output server-side, so the
    /// `onlineOnly` filter here is just a post-step convenience. We
    /// don't run a different `adb` command for it.
    public func listUnifiedDevices(onlineOnly: Bool = false) throws -> [Device] {
        let raw = try listDevices()
        let filtered = onlineOnly ? raw.filter { $0.isOnline } : raw
        return filtered.map { device in
            Device(
                udid: device.serial,
                name: device.model ?? device.product ?? device.serial,
                platform: .android,
                kind: device.isEmulator ? .emulator : .physical,
                state: device.state,
                runtime: "Android"
            )
        }
    }

    /// Return the process-shared `BridgeClient` for `serial`.
    ///
    /// In a one-shot CLI invocation this just builds a single client
    /// and tears down with the process. Inside the `sim-use daemon`
    /// process the same instance persists across requests, keeping the
    /// auth token + adb forward + URLSession warm.
    public func bridge(serial: String) -> BridgeClient {
        BridgeClientRegistry.shared(for: serial, adb: adb)
    }

    struct Observation {
        let root: ElementNode
        let keyguard: Bool
        let raw: Data
        let outline: Outline
        let emptyWebView: Outline.Frame?

        init(root: ElementNode, raw: Data, display: DisplayMetrics?, options: AndroidOutlineRenderer.RendererOptions, keyguard: Bool = false) {
            self.keyguard = keyguard
            self.root = root
            self.raw = raw
            (outline, emptyWebView) = AndroidOutlineRenderer.renderForRead(root: root, display: display, options: options)
        }
    }

    func observe(
        serial: String, options: AndroidOutlineRenderer.RendererOptions = .default
    ) throws -> Observation {
        let client = bridge(serial: serial)
        _ = try client.ping()

        let rawBytes = try client.fetchTreeRaw()
        let decoded = try decodeTree(rawBytes)
        guard let root = decoded.root else {
            throw BridgeError.malformedEnvelope(underlying: "Bridge returned a tree without a root element")
        }

        CommandKeyguard.current?.read(decoded.keyguard)
        return Observation(root: root, raw: rawBytes, display: decoded.display, options: options, keyguard: decoded.keyguard)
    }

    /// End-to-end describe-ui pipeline: ensure connection, fetch tree,
    /// normalize, render, and write the outline cache.
    public func describeUI(
        serial: String,
        options: AndroidOutlineRenderer.RendererOptions = .default,
        includeRaw: Bool = true,
        writeCache: Bool = true
    ) throws -> DescribeUIResult {
        let frame = try observe(serial: serial, options: options)
        return try result(for: frame, serial: serial, includeRaw: includeRaw, writeCache: writeCache)
    }

    func result(
        for frame: Observation, serial: String, includeRaw: Bool, writeCache: Bool
    ) throws -> DescribeUIResult {
        let root = frame.root
        let outline = frame.outline
        // Timing-insensitive crash detection: if the system crash dialog
        // ("<app> keeps stopping") is on screen, surface it as a banner
        // above the outline (so the default text surface can't miss it)
        // plus a structured `crashDialog` field for `--json`. App-agnostic
        // and level-triggered by the current tree — no state, works
        // standalone. Independent of the daemon's process-liveness signal;
        // either alone is a sufficient crash hint.
        let crashDialog = AndroidCrashDialogDetector.detect(root: root)
        let outlineText: String
        if let crashDialog {
            outlineText = CrashDialogBanner.banner(for: crashDialog) + "\n" + outline.text
        } else {
            outlineText = outline.text
        }

        // Parsing the wire bytes into a `JSONValue` is ~30 ms on a
        // 200 KB tree, and encoding it across the daemon socket is
        // another ~80 ms. Only pay that cost when the caller has asked
        // for `--json` output (the only consumer of `raw`).
        let rawJSON: JSONValue? = includeRaw ? try JSONValue.decode(from: frame.raw) : nil

        var snapshotId: String?
        if writeCache {
            let payload = OutlineCache.makePayload(outline: outline, udid: serial, appPackage: root.package)
            do {
                try OutlineCache.writePayload(payload, udid: serial)
                snapshotId = payload.snapshotId
            } catch {
                OutlineCache.invalidate(udid: serial)
                OutputStreamWriter.write(
                    "warning: failed to write outline cache for \(serial): \(error.localizedDescription)\n",
                    to: .standardError
                )
            }
        }

        return DescribeUIResult(
            platform: .android,
            raw: rawJSON,
            outline: outlineText,
            entries: outline.entries,
            lists: outline.lists,
            screen: outline.screen,
            appLabel: outline.appLabel,
            appPackage: root.package,
            snapshotId: snapshotId,
            crashDialog: crashDialog,
            moreBelow: outline.moreBelow ? true : nil
        )
    }

    // MARK: - Init / bootstrap

    public struct InitOptions: Sendable {
        public var apkPath: String?
        public var packageName: String
        public var serviceClass: String
        public init(
            apkPath: String? = nil,
            packageName: String = BridgeClient.bridgePackageName,
            serviceClass: String = "com.linecorp.simuse.devicebridge.service.SimuseAccessibilityService"
        ) {
            self.apkPath = apkPath
            self.packageName = packageName
            self.serviceClass = serviceClass
        }
    }

    public struct InitReport: Sendable {
        public let serial: String
        public let bridgeVersion: String
        public let protocolVersion: Int
        public let authTokenInstalled: Bool
        public let portForward: Int
        public let bridgeHost: String
    }

    /// Runs the 6-step bridge bootstrap: install APK → register the
    /// a11y service → enable a11y globally → toggle the HTTP server →
    /// fetch the auth token → port-forward + ping.
    /// Idempotent: rerunning on an initialized device is a no-op for
    /// every step except APK install (`install -r`).
    public func initialize(serial: String, options: InitOptions = InitOptions()) throws -> InitReport {
        try initialize(serial: serial, options: options, client: BridgeClient(adb: adb, serial: serial))
    }

    func initialize(
        serial: String,
        options: InitOptions,
        client: BridgeClient,
        registrationTimeout: TimeInterval = accessibilityRegistrationTimeout,
        startupTimeout: TimeInterval = 3
    ) throws -> InitReport {
        // Step 1: install (or reinstall) APK.
        let apkPath = try options.apkPath ?? Self.bundledAPKPath()
        guard FileManager.default.fileExists(atPath: apkPath) else {
            throw BridgeError.transport(underlying: "Bridge APK not found at \(apkPath). Build it first via `bridge/` Gradle, or pass --apk-path.", serial: nil)
        }
        // Only the bundled APK under the bridge's own package id may
        // replace an installed bridge. A custom `--apk-path` or package
        // can be anything, and removing a working bridge for an APK that
        // then fails to install would leave the device worse off.
        try installBridge(serial: serial, apkPath: apkPath, replacingInstalledBridge: Self.mayReplaceInstalledBridge(options))

        // Steps 2+3: register the a11y service and enable a11y globally,
        // then poll until the settings stick. AccessibilityManagerService
        // rescans installed services asynchronously after `pm install`;
        // writes made during that window reference a component AMS does
        // not yet know about, and AMS reverts them — taking
        // `accessibility_enabled` back to 0 along with the service list.
        // Without polling, the first `init` on a real device loses the
        // race and surfaces as an opaque "network connection was lost"
        // at step 6.
        //
        // Step 4: toggle the in-process HTTP server.
        //
        // Steps 5+6: discover the token and port, port-forward, and ping for
        // the protocol_version check. Settings can settle before
        // onServiceConnected publishes the listener, so discovery uses a
        // three-second soft polling budget; adb query duration is additional.
        // A reported bind failure stops polling without another query.
        //
        // AMS can also process the install after the settings read back
        // correctly, and remove the service then. The bridge never starts in
        // that case, so a failed connection registers the service again. All
        // registrations share one budget, and an error that the bridge itself
        // reported is final.
        //
        // When the package change interrupts the bind, AMS can also list the
        // service as bound although the service was never told. It stays like
        // that until the service is removed and registered again, so do that
        // once. Leave the setting alone when it lists other services, or when
        // no time is left to register again.
        let component = "\(options.packageName)/\(options.serviceClass)"
        let deadline = Date().addingTimeInterval(registrationTimeout)
        let connected: (ping: PingResult, remotePort: Int)
        var restarted = false
        while true {
            try waitForAccessibilityRegistration(
                serial: serial,
                component: component,
                timeout: deadline.timeIntervalSinceNow
            )
            try AuthTokenFetcher.toggleSocketServer(adb: adb, serial: serial, enabled: true)
            do {
                connected = try client.connectAfterBridgeStart(startupTimeout: startupTimeout)
                break
            } catch let error as BridgeError {
                guard case .transport(let underlying, _) = error,
                      !underlying.hasPrefix(AuthTokenFetcher.startupFailurePrefix),
                      let settings = try? accessibilitySettings(serial: serial),
                      Date() < deadline
                else { throw error }
                if settings.isRegistered(component) {
                    guard !restarted,
                          settings.services == component,
                          deadline.timeIntervalSinceNow > Self.accessibilityRemovalDelay
                    else { throw error }
                    restarted = true
                    try changeAccessibilitySetting(serial: serial, key: "enabled_accessibility_services", value: nil)
                    HostWait.block(seconds: Self.accessibilityRemovalDelay)
                }
            }
        }

        return InitReport(
            serial: serial,
            bridgeVersion: connected.ping.bridgeVersion,
            protocolVersion: connected.ping.protocolVersion,
            // Discovery fails without a token, so a connection implies one.
            authTokenInstalled: true,
            portForward: connected.remotePort,
            bridgeHost: client.connection.bridgeHost
        )
    }

    static func mayReplaceInstalledBridge(_ options: InitOptions) -> Bool {
        options.apkPath == nil && options.packageName == BridgeClient.bridgePackageName
    }

    /// `adb install -r` failure codes that only removing the installed
    /// bridge can clear.
    static let replaceableInstallFailures = [
        "INSTALL_FAILED_UPDATE_INCOMPATIBLE",
        "INSTALL_FAILED_VERSION_DOWNGRADE",
    ]

    /// Whether adb's install output reports one of
    /// `replaceableInstallFailures`. Matches adb's `Failure [CODE` form
    /// so an APK path that happens to contain a code does not count.
    static func isReplaceableInstallFailure(_ output: String) -> Bool {
        replaceableInstallFailures.contains { output.contains("Failure [\($0)") }
    }

    /// Install the bridge APK. With `replacingInstalledBridge`, an
    /// installed copy that `install -r` refuses to update is removed
    /// first. The bridge is debug-signed, and the debug keystore is per
    /// machine, so a release build and a local `scripts/build-bridge.sh`
    /// build carry different signatures; switching between them on one
    /// device otherwise dead-ends `init` with a raw
    /// `INSTALL_FAILED_UPDATE_INCOMPATIBLE`. The bridge keeps no user
    /// data (the auth token is re-issued on every start), so removing
    /// it is safe.
    func installBridge(serial: String, apkPath: String, replacingInstalledBridge: Bool) throws {
        do {
            _ = try adb.install(serial: serial, apkPath: apkPath, reinstall: true, grantPermissions: true)
        } catch BridgeError.adbFailure(_, _, let stderr)
            where replacingInstalledBridge && Self.isReplaceableInstallFailure(stderr) {
            OutputStreamWriter.write(
                "note: the installed bridge on \(serial) cannot be updated in place (different signature or newer version); reinstalling it.\n",
                to: .standardError
            )
            _ = try adb.uninstall(serial: serial, packageName: BridgeClient.bridgePackageName)
            _ = try adb.install(serial: serial, apkPath: apkPath, reinstall: true, grantPermissions: true)
        }
    }

    /// How long `initialize` will poll for the a11y settings to stick
    /// before giving up. Real devices typically settle in under a
    /// second; we cap at 10s so a permanent block (e.g. Android 13+
    /// Restricted Settings) surfaces an actionable error instead of
    /// hanging the user.
    static let accessibilityRegistrationTimeout: TimeInterval = 10

    /// AMS reads the setting asynchronously. This gives it time to see that
    /// the service is gone before `initialize` registers it again.
    private static let accessibilityRemovalDelay: TimeInterval = 0.5

    private struct AccessibilitySettings {
        let services: String
        let enabled: String

        var components: [String] {
            services == "null" ? [] : services.split(separator: ":").map(String.init)
        }

        func isRegistered(_ component: String) -> Bool {
            components.contains(component) && enabled == "1"
        }
    }

    private func accessibilitySettings(serial: String) throws -> AccessibilitySettings {
        func read(_ key: String) throws -> String {
            try adb.shell(serial: serial, args: ["settings", "get", "secure", key])
                .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return try AccessibilitySettings(
            services: read("enabled_accessibility_services"), enabled: read("accessibility_enabled"))
    }

    private func changeAccessibilitySetting(serial: String, key: String, value: String?) throws {
        var args = ["settings", value == nil ? "delete" : "put", "secure", key]
        if let value {
            // adb joins arguments for the device shell. Service names can contain '$'.
            args.append("'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'")
        }
        do {
            try adb.shell(serial: serial, args: args)
        } catch BridgeError.adbFailure(_, _, let stderr)
            where stderr.contains("SecurityException") || stderr.contains("WRITE_SECURE_SETTINGS") {
            throw BridgeError.transport(underlying: """
                Android denied a change to \(key). In the bridge's App info menu, choose Allow restricted settings \
                if needed. Under Settings → Accessibility → Downloaded apps, enable sim-use device bridge, \
                then run `sim-use android init --device \(serial)` again.
                """, serial: nil)
        }
    }

    /// Some devices allow adb to read secure settings but only the user can change them.
    private func waitForAccessibilityRegistration(
        serial: String,
        component: String,
        timeout: TimeInterval,
        pollInterval: TimeInterval = 0.25
    ) throws {
        let deadline = Date().addingTimeInterval(timeout)
        // During an APK update Android can keep the service listed but briefly
        // clear the global flag. Give it a chance to restore the flag itself.
        let rebindDeadline = Date().addingTimeInterval(1)
        var lastObserved = "uninitialized"
        repeat {
            let current = try accessibilitySettings(serial: serial)
            if current.isRegistered(component) { return }
            if current.components.contains(component) {
                if Date() < rebindDeadline {
                    lastObserved = "bridge listed, accessibility_enabled=\(current.enabled)"
                    HostWait.blockingPoll(seconds: pollInterval)
                    continue
                }
            } else {
                let updated = (current.components + [component]).joined(separator: ":")
                try changeAccessibilitySetting(serial: serial, key: "enabled_accessibility_services", value: updated)
            }
            if current.enabled != "1" {
                try changeAccessibilitySetting(serial: serial, key: "accessibility_enabled", value: "1")
            }
            let settings = try accessibilitySettings(serial: serial)
            if settings.isRegistered(component) { return }
            lastObserved = "enabled_accessibility_services=\(settings.services), accessibility_enabled=\(settings.enabled)"
            HostWait.blockingPoll(seconds: pollInterval)
        } while Date() < deadline
        throw BridgeError.transport(underlying: """
            AccessibilityService registration never stuck after \(Int(timeout.rounded()))s of polling. \
            Last observed: \(lastObserved). \
            This usually means Android's Restricted Settings is blocking ADB-installed apps \
            from being granted accessibility. Enable it manually under \
            Settings → Accessibility → sim-use device bridge, then re-run `sim-use android init`.
            """, serial: nil)
    }

    public static func bundledAPKPath() throws -> String {
        guard let url = Bundle.module.url(
            forResource: "sim-use-device-bridge",
            withExtension: "apk",
            subdirectory: "Resources"
        ) else {
            throw BridgeError.transport(underlying: "Bridge APK not found in module bundle. Build it locally via `scripts/build-bridge.sh` (requires Android SDK + JDK 17+).", serial: nil)
        }
        return url.path
    }

    // MARK: - Tree decoding

    private func decodeTree(_ data: Data) throws -> (root: ElementNode?, display: DisplayMetrics?, keyguard: Bool) {
        let envelope = try JSONDecoder().decode(BridgeEnvelope<ElementNode>.self, from: data)
        if !envelope.isSuccess {
            throw BridgeError.applicationError(status: envelope.status, code: envelope.code, message: envelope.error)
        }
        return (envelope.result, envelope.display, envelope.keyguard == true)
    }
}