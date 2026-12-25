// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import CompanionUtilities
import FBSimulatorControl
@preconcurrency import FBControlCore
import SimUseCore
import SimUseVideo

/// iOS Simulator backend for the `screenshot` verb. Mirrors the flag
/// surface of top-level `Screenshot` and is also reachable directly
/// as `sim-use ios screenshot`. The top-level command resolves the
/// target platform via `PlatformRouter` and forwards iOS UDIDs
/// through here.
public struct IOSSimScreenshotCommand: SimUseExecutableCommand {
    public struct ExecutionResult: Codable, CommandAdvisoryProviding {
        public let path: String
        /// Encoded next to `path` as `width`, `height` and `matchesUI`.
        public let image: ScreenshotImage?
        /// Set when the capture was redirected to the "Resizable" display
        /// of an active resizable app session (issue #143), or when the image
        /// and `ui` do not share their coordinates. Excluded from
        /// the encoded `data` payload via `CodingKeys` — the envelope
        /// hoists it to the top-level `advisory` key; see
        /// `CommandAdvisoryProviding` for the contract.
        public var commandAdvisory: CommandAdvisory? = nil

        public init(path: String, image: ScreenshotImage? = nil, commandAdvisory: CommandAdvisory? = nil) {
            self.path = path
            self.image = image
            self.commandAdvisory = commandAdvisory
        }

        private enum CodingKeys: String, CodingKey {
            case path
        }

        public init(from decoder: Decoder) throws {
            path = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .path)
            image = try? ScreenshotImage(from: decoder)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(path, forKey: .path)
            try image?.encode(to: encoder)
        }

        /// The path alone on stdout, for scripts.
        public var output: CommandOutput {
            CommandOutput(
                stdout: path + "\n",
                stderr: "Screenshot saved to \(path)\(image.map { " (\($0.summary))" } ?? "")\n"
            )
        }
    }

    public static let configuration = CommandConfiguration(
        commandName: "screenshot",
        abstract: "Capture a screenshot from the simulator display and save it as a PNG file",
        discussion: """
        The image has the size and orientation of the `ui` coordinates, so a
        point in it is a point for `tap --point`. When small text is not
        readable, use --full-resolution.
        """
    )

    @OptionGroup public var device: DeviceOptions

    @Option(help: "Output PNG file path. Defaults to 'Simulator Screenshot - <device name> - <timestamp>.png' in the current directory.")
    public var output: String?

    @OptionGroup public var options: ScreenshotOptions

    @OptionGroup public var json: JSONOutputOptions

    public var jsonOutput: Bool { json.enabled }

    public init() {}

    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
    }

    public var simulatorUDIDForDaemon: String? { device.resolved }

    public var daemonBypass: Bool { true }

    public func format(_ result: ExecutionResult) -> CommandOutput {
        result.output
    }

    public func execute() async throws -> ExecutionResult {
        let logger = SimUseLogger()
        try await performGlobalSetup(logger: logger)

        let trimmedUDID = device.resolved.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUDID.isEmpty else {
            throw CLIError(errorDescription: "Simulator UDID cannot be empty. Use --udid to specify a simulator.")
        }

        let simulatorSet = try await getSimulatorSet(deviceSetPath: nil, logger: logger, reporter: EmptyEventReporter.shared)
        guard let targetSimulator = simulatorSet.allSimulators.first(where: { $0.udid == trimmedUDID }) else {
            throw CLIError(errorDescription: "Simulator with UDID \(trimmedUDID) not found.")
        }

        guard targetSimulator.state == .booted else {
            let stateDescription = FBiOSTargetStateStringFromState(targetSimulator.state)
            throw CLIError(errorDescription: "Simulator \(trimmedUDID) is not booted. Current state: \(stateDescription)")
        }

        let outputURL = try Self.prepareOutputURL(output: output, simulatorName: targetSimulator.name)

        // Multi-display screenshots must address a display explicitly: idb's
        // default framebuffer can select the inactive inner panel even when
        // CoreDevice identifies the cover as primary.
        // Work record: docs/ai/010-display-routing/005-cover-screenshot.md.
        let layout: ScreenshotLayout?
        var advisories: [CommandAdvisory] = []
        var secondary: SimulatorDisplay?
        let routing = await RoutingDisplayResolver.current(udid: trimmedUDID)
        let topology = await SimulatorDisplayTopologyMonitor.shared.state(for: trimmedUDID).topology
        switch routing {
        case .main:
            if let topology, topology.isMultiDisplay,
               let display = topology.primary, display.kind == .integrated {
                layout = try Self.capture(display, udid: trimmedUDID, to: outputURL)
            } else {
                let screenshotData = try await VideoFrameUtilities.captureScreenshotData(from: targetSimulator)
                try screenshotData.write(to: outputURL)
                let panel = NativePortraitSize(screenInfo: targetSimulator.screenInfo)?
                    .canvas(deviceCapabilities: targetSimulator.device.deviceType?.capabilities)
                let display = topology?.primary
                layout = panel.map { ScreenshotLayout(panel: $0, orientation: display?.rotation.interfaceOrientation ?? .portrait) }
                if display?.isRotationReported != true {
                    advisories.append(ScreenshotAdvisory.orientationUnknown)
                }
            }
        case .resizable(let session, let display):
            logger.info().log("Resizable app session active; capturing display \(session.displayUniqueID) via simctl")
            let pixelSize = try DisplayScreenshot.capture(
                udid: trimmedUDID, displayUniqueID: session.displayUniqueID, displayName: session.displayName, to: outputURL
            )
            layout = pixelSize.flatMap { ScreenshotLayout(uprightPixels: $0, pointScale: display?.pointScale ?? 0) }
            // The default image has the size in points, not these pixels.
            advisories.append(ResizableAppSessionAdvisory.screenshot(
                session: session, pixelSize: options.fullResolution ? pixelSize : nil
            ))
        case .secondary(let display):
            logger.info().log("App is on secondary display \(display.name); capturing display \(display.uniqueID) via simctl")
            secondary = display
            layout = try Self.capture(display, udid: trimmedUDID, to: outputURL)
        }

        let captured = try Data(contentsOf: outputURL)
        guard !options.fullResolution, let layout else {
            return ExecutionResult(
                path: outputURL.path,
                image: ScreenshotImage(png: captured, matchesUI: false),
                commandAdvisory: .merged(advisories.filter { $0.kind == .resizableAppSession })
            )
        }
        try ScreenshotRenderer.render(captured, layout: layout).write(to: outputURL, options: .atomic)

        // A Resize Mode capture is already cut to the app. An unknown
        // orientation already says that the coordinates may not match.
        if advisories.isEmpty {
            let app = try? await targetSimulator.frontmostApplicationFrame(displayId: routing.accessibilityDisplayID).size
            if let mismatch = ScreenshotAdvisory.mismatch(app: app, layout: layout, secondary: secondary) {
                advisories.append(mismatch)
            }
        }
        return ExecutionResult(
            path: outputURL.path,
            image: ScreenshotImage(
                width: layout.width, height: layout.height,
                matchesUI: !advisories.contains { $0.kind != .resizableAppSession }
            ),
            commandAdvisory: .merged(advisories)
        )
    }

    /// Captures one built-in display of an iPhone Duo.
    private static func capture(_ display: SimulatorDisplay, udid: String, to url: URL) throws -> ScreenshotLayout? {
        try DisplayScreenshot.capture(udid: udid, displayUniqueID: display.uniqueID, displayName: display.name, to: url)
            .flatMap { ScreenshotLayout(uprightPixels: $0, pointScale: display.pointScale) }
    }

    /// Resolve the user-supplied `--output` argument into a concrete
    /// file URL using iOS naming conventions. Public so tests can
    /// pin the path expansion behaviour without spinning up an
    /// FBSimulator. Path semantics live in `OutputFilePath`, shared
    /// with the video verbs and the physical-device screenshot. The
    /// simulator name is user-editable free text (simctl accepts any
    /// name), so it is collapsed into a single safe path component —
    /// "My iPhone/Work" must not turn the default output into a
    /// directory hierarchy.
    public static func prepareOutputURL(output: String?, simulatorName: String) throws -> URL {
        let url = OutputFilePath.resolve(output: output) {
            "Simulator Screenshot - \(OutputFilePath.safeFilenameComponent(simulatorName)) - \(formatTimestamp(Date())).png"
        }
        try OutputFilePath.prepare(url)
        return url
    }

    /// Shared timestamp format used by both iOS and Android default
    /// filenames so paired screenshots from cross-platform sessions
    /// sort together.
    public static func formatTimestamp(_ date: Date) -> String {
        OutputFilePath.screenshotTimestamp(date)
    }

}