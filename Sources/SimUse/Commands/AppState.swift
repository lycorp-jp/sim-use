// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore
import AndroidBackend
import iOSSimBackend
import iOSDeviceBackend

/// `sim-use app-state` — a lightweight, cross-platform read of which apps
/// are running on the device (no accessibility-tree fetch), plus the
/// `--reset` baseline control for crash detection (issue #81).
///
/// Routes through the per-UDID daemon like the interaction verbs so that
/// `--reset` re-baselines the *daemon's* `ProcessLivenessTracker` and
/// clears any pending crash signal. `managesLivenessState` keeps dispatch
/// from auto-evaluating the tracker for this command (it owns it).
struct AppState: SimUseExecutableCommand {
    static let configuration = CommandConfiguration(
        commandName: "app-state",
        abstract: AppStateHelp.abstract
    )

    @OptionGroup var device: DeviceOptions

    @Option(
        name: .customLong("bundle-id"),
        help: ArgumentHelp(
            AppStateHelp.bundleId,
            valueName: "id"
        )
    )
    var bundleId: String?

    @Flag(
        name: .customLong("reset"),
        help: ArgumentHelp(AppStateHelp.reset)
    )
    var reset: Bool = false

    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }

    var simulatorUDIDForDaemon: String? { device.resolved }

    var managesLivenessState: Bool { true }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    // MARK: - Result

    typealias AppProcess = AppStateReport.AppProcess
    typealias AppStateQuery = AppStateReport.AppStateQuery
    typealias ExecutionResult = AppStateReport.ExecutionResult

    func execute() async throws -> ExecutionResult {
        let udid = device.resolved
        switch PlatformRouter.resolve(udid: udid) {
        case .android:
            return try AndroidAppStateCommand.performAppState(
                serial: udid, bundleId: bundleId, reset: reset
            )
        case .iOSDevice:
            guard !reset else {
                throw TargetCapabilityError.physicalIOS(
                    verb: "app-state --reset", reason: "Crash detection needs a persistent daemon.",
                    alternative: "Run `sim-use app-state` without --reset to list the running apps.")
            }
            return Self.buildResult(platform: "ios", snapshot: try DeviceApps(udid: udid).snapshot(), bundleId: bundleId, didReset: false)
        case .iOSSim, .none:
            break
        }
        let probed = BundleIdentifierResolver.appSnapshot(udid: udid)

        // A nil probe means the process list could not be read (device
        // busy, mid-boot, or disconnected). Surface that as an error
        // rather than reporting a misleading empty "not_running" result.
        guard let snapshot = probed else {
            throw CLIError(errorDescription:
                "Could not read the running-process list from \(udid). " +
                "The device may be busy, mid-boot, or disconnected — retry in a moment.")
        }

        if reset {
            // In the daemon this re-baselines the live tracker; standalone
            // (no daemon) resets a per-invocation instance and is a no-op
            // across commands — documented.
            DaemonDispatch.processTracker.reset(to: snapshot, now: Date())
        }

        return Self.buildResult(
            platform: "ios",
            snapshot: snapshot,
            bundleId: bundleId,
            didReset: reset
        )
    }

    /// Pure snapshot → result mapping. Exposed for tests.
    static func buildResult(
        platform: String,
        snapshot: AppSnapshot,
        bundleId: String?,
        didReset: Bool
    ) -> ExecutionResult {
        AppStateReport.buildResult(
            platform: platform, snapshot: snapshot, bundleId: bundleId, didReset: didReset
        )
    }

    func format(_ result: ExecutionResult) -> CommandOutput {
        AppStateReport.format(result)
    }
}
