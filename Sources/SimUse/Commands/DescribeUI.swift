// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore
import AndroidBackend
import iOSSimBackend
import iOSDeviceBackend

/// Top-level cross-platform `describe-ui` verb. Owns the flag surface
/// and resolves the target platform, then delegates to the per-backend
/// command (`IOSSimDescribeUICommand` for iOS Simulator UDIDs,
/// `AndroidDescribeUICommand.performDescribeUI` for adb serials).
///
/// `--include-offscreen` is Android-only — silently ignored on iOS
/// (the iOS pipeline has no equivalent visibility flag).
struct DescribeUI: SimUseExecutableCommand {
    typealias ExecutionResult = IOSSimDescribeUICommand.ExecutionResult

    static let configuration = CommandConfiguration(
        abstract: "Describes the UI hierarchy of a simulator or device using accessibility information.",
        discussion: """
        On a physical iPhone or iPad this reads any app, and the positions are
        points that `tap --point` accepts. When the device cannot give the
        positions, the output says why and has none.
        The elements of a web page are listed where the device reports them:
        on iOS 27.2.1 that is 0.7 to 1.5 points too low after a scroll.
        """,
        aliases: ["ui"]
    )

    @OptionGroup var device: DeviceOptions

    @Option(
        name: .customLong("point"),
        help: ArgumentHelp(
            "Describe only the accessibility element at screen coordinates x,y.",
            valueName: "x,y"
        )
    )
    var point: CoordinatePair?

    @Option(
        name: .customLong("max-probes"),
        help: ArgumentHelp(
            "Probe budget for collapsed-children / blind-zone recovery (default 300). Higher values expand coverage in large WebView-like regions at the cost of latency. 0 turns this recovery off, and also the check for missed web controls.",
            valueName: "n"
        )
    )
    var maxProbes: Int = 300

    @Option(
        name: .customLong("min-cell-size"),
        help: ArgumentHelp(
            "Minimum quadtree cell size in points (default 14). Lower values reach finer elements (thin nav bars, tiny icons) at the cost of more probes.",
            valueName: "pt"
        )
    )
    var minCellSize: Double = 14

    @Option(
        name: .customLong("seed-cell-width"),
        help: ArgumentHelp(
            "Initial X-stride of the quadtree seed grid in points (default 160). Advanced tuning — smaller values give finer X-resolution but more seed probes; larger values are faster on wide-element screens.",
            valueName: "pt"
        )
    )
    var seedCellWidth: Double = 160

    @Option(
        name: .customLong("seed-cell-height"),
        help: ArgumentHelp(
            "Initial Y-stride of the quadtree seed grid in points (default 80). Advanced tuning — lower it if the screen has many thin horizontal rows you want to reach in the first probe pass.",
            valueName: "pt"
        )
    )
    var seedCellHeight: Double = 80

    @OptionGroup var deepRead: DeepReadOptions

    @OptionGroup var json: JSONOutputOptions

    @Flag(
        name: .customLong("no-raw"),
        help: "With --json, omit the raw accessibility tree (`data.raw`) from the envelope. `outline` / `entries` / `lists` are unaffected; on real app screens the raw tree typically dominates the payload."
    )
    var noRaw: Bool = false

    var jsonOutput: Bool { json.enabled }

    @Flag(
        name: .customLong("include-offscreen"),
        help: "Android-only. Include nodes whose `isVisibleToUser` is false (recycled list cells, off-screen ViewPager neighbours, fragments mid-detach). Default is to filter them out — they pad the outline with rows the user can't actually see. Ignored on iOS (the iOS pipeline has no equivalent visibility flag)."
    )
    var includeOffscreen: Bool = false

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    var simulatorUDIDForDaemon: String? { device.resolved }

    func validate() throws {
        try IOSSimDescribeUICommand.validatePoint(point)
        try IOSSimDescribeUICommand.validateOptions(
            maxProbes: maxProbes,
            minCellSize: minCellSize,
            seedCellWidth: seedCellWidth,
            seedCellHeight: seedCellHeight
        )
    }

    func execute() async throws -> ExecutionResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try executeAndroid()
        case .iOSDevice:
            return try await executeIOSDevice()
        case .iOSSim, .none:
            return try await executeIOSSim()
        }
    }

    func format(_ result: ExecutionResult) -> CommandOutput {
        .raw(result.outline)
    }

    private func executeIOSSim() async throws -> ExecutionResult {
        let sub = makeIOSSubcommand()
        return try await sub.execute()
    }

    /// Construct the backend command and copy every parsed flag across.
    /// A missed field stays in ArgumentParser's wrapper-definition state
    /// and traps on first read (#42) — pinned by
    /// `ForwarderInitializationGuardTests`.
    func makeIOSSubcommand() -> IOSSimDescribeUICommand {
        var sub = IOSSimDescribeUICommand()
        sub.point = point
        sub.maxProbes = maxProbes
        sub.minCellSize = minCellSize
        sub.seedCellWidth = seedCellWidth
        sub.seedCellHeight = seedCellHeight
        sub.device = device
        sub.deepRead = deepRead
        sub.json = json
        sub.noRaw = noRaw
        return sub
    }

    /// Physical-iOS dispatch. The read with positions gives the same result
    /// as a simulator. Where it is not available, the audit-channel reader
    /// (`IOSDeviceCommand.UI.performUI`, shared with `sim-use ios-device ui`)
    /// gives its restricted shape, and an advisory tells why. The probe-tuning
    /// flags (`--max-probes` etc.) drive the simulator quadtree and have no
    /// meaning here; like `--include-offscreen` on iOS, they are ignored.
    private func executeIOSDevice() async throws -> ExecutionResult {
        do {
            let snapshot = try await DeviceScreenReader.read(
                udid: device.resolved, point: point, includeRaw: jsonOutput && !noRaw)
            let screen = try PhysicalScreen(snapshot, compactStatusBar: !jsonOutput && point == nil)
            if point == nil { try Self.checkHasElements(screen) }
            // One element must not replace the numbers of the whole screen.
            let snapshotId = point == nil ? Self.writePhysicalAliases(screen, udid: device.resolved) : nil
            return try Self.physicalExecutionResult(from: screen, includeRaw: jsonOutput && !noRaw, snapshotId: snapshotId)
        } catch let unavailable as DeviceScreenReader.Unavailable {
            return try await Self.withoutPositions(unavailable, point: point, udid: device.resolved) {
                try await IOSDeviceCommand.UI.performUI(udid: device.resolved)
            }
        }
    }

    /// On the Home Screen of an iPad, the app in front can be a service of the
    /// Dock that has no elements, while the icons belong to another app.
    static func checkHasElements(_ screen: PhysicalScreen) throws {
        guard screen.roots.allSatisfy({ $0.children?.isEmpty ?? true }) else { return }
        throw DeviceReadError.noElements(app: screen.outline.appLabel)
    }

    /// The result of the older reader, or the reason that also tells how to recover.
    static func withoutPositions(
        _ unavailable: DeviceScreenReader.Unavailable, point: CoordinatePair?, udid: String,
        audit: () async throws -> IOSDeviceCommand.UI.ExecutionResult
    ) async throws -> ExecutionResult {
        guard point == nil else {
            if unavailable.isFault { throw unavailable.failure }
            throw TargetCapabilityError.physicalIOS(
                verb: "describe-ui --point",
                reason: "it needs the positions of the elements. \(unavailable.reason).",
                alternative: "Run `sim-use ui --device \(udid)` and read the full outline; elements are addressed by `#<id>` or label."
            )
        }
        do {
            return physicalExecutionResult(
                from: try await audit(), reason: unavailable.reason, hint: unavailable.isServiceStuck ? unavailable.hint : nil)
        } catch where unavailable.isServiceStuck {
            throw unavailable.failure
        }
    }

    /// The id of the stored table. A failure must not hide the outline, but it
    /// leaves no table with other numbers than the printed ones.
    static func writePhysicalAliases(_ screen: PhysicalScreen, udid: String, home: URL = OutlineCache.homeDirectory) -> String? {
        let payload = screen.payload(udid: udid)
        do {
            try OutlineCache.writePayload(payload, udid: udid, home: home)
            return payload.snapshotId
        } catch {
            OutlineCache.invalidate(udid: udid, home: home)
            return nil
        }
    }

    static func physicalExecutionResult(from screen: PhysicalScreen, includeRaw: Bool, snapshotId: String? = nil) throws -> ExecutionResult {
        let (snapshot, outline) = (screen.snapshot, screen.outline)
        return ExecutionResult(
            platform: "ios",
            kind: "physical",
            raw: includeRaw ? try JSONValue.decode(from: snapshot.elements) : nil,
            outline: outline.text,
            entries: outline.entries,
            lists: outline.lists,
            screen: outline.screen,
            appLabel: outline.appLabel,
            appPackage: "",
            snapshotId: snapshotId,
            orientation: snapshot.orientation?.rawValue,
            deviceRead: snapshot.report,
            commandAdvisory: snapshot.report.webPage?.isComplete == false
                ? CommandAdvisory(kind: .webPageIncomplete, message: "Not all elements of the web page could be checked. Some that are on the screen can be missing.")
                : nil
        )
    }

    /// Pure reshape of the audit-channel result into the shared
    /// envelope, split out so tests can pin the restricted shape
    /// without a device: no `raw` tree, no `entries`/`lists` (the channel
    /// exposes no frames, so there is nothing to alias or sort), no `screen`.
    /// The outline text, with its summary line, is byte-identical to
    /// `ios-device ui`; elements are addressed by the `#id`s it renders.
    static func physicalExecutionResult(from result: IOSDeviceCommand.UI.ExecutionResult, reason: String, hint: String? = nil) -> ExecutionResult {
        ExecutionResult(
            platform: "ios",
            kind: "physical",
            raw: nil,
            outline: IOSDeviceCommand.UI.renderedText(result),
            entries: [],
            lists: [],
            screen: nil,
            appLabel: "",
            appPackage: "",
            deviceRead: DeviceReadReport(method: .audit, reason: reason),
            commandAdvisory: CommandAdvisory(
                kind: .devicePositionsUnavailable, message: "This read has no positions and only shows apps that are signed for development. \(reason).\(hint.map { " \($0)" } ?? "")")
        )
    }

    /// Android dispatch: routes through `AndroidDescribeUICommand.performDescribeUI`
    /// (shared with `sim-use android describe-ui`) and reshapes the
    /// cross-platform `DescribeUIResult` into this command's local
    /// `ExecutionResult` shape so callers — including the daemon
    /// wire — see a single envelope regardless of platform.
    private func executeAndroid() throws -> ExecutionResult {
        let result = try AndroidDescribeUICommand.performDescribeUI(
            udid: device.resolved,
            includeOffscreen: includeOffscreen,
            includeRaw: jsonOutput && !noRaw,
            compactListRows: !jsonOutput
        )
        return ExecutionResult(
            platform: result.platform.rawValue,
            raw: result.raw,
            outline: result.outline,
            entries: result.entries,
            lists: result.lists,
            screen: result.screen,
            appLabel: result.appLabel,
            appPackage: result.appPackage,
            snapshotId: result.snapshotId,
            crashDialog: result.crashDialog,
            moreBelow: result.moreBelow
        )
    }
}