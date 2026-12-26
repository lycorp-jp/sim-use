// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// `sim-use android describe-ui` — render the Android device's current
/// UI through the bridge into the cross-platform outline shape.
public struct AndroidDescribeUICommand: SimUseExecutableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "describe-ui",
        abstract: "Describe the Android device's current UI via the bridge.",
        aliases: ["ui"]
    )

    @OptionGroup public var device: AndroidDeviceOptions

    @Flag(name: .customLong("json"), help: "Emit the unified `{ok, data: DescribeUIResult}` envelope (compact, sortedKeys). Includes the raw bridge tree under `data.raw` unless --no-raw is passed.")
    public var jsonOutput: Bool = false

    @Flag(
        name: .customLong("no-raw"),
        help: "With --json, omit the raw bridge tree (`data.raw`) from the envelope. `outline` / `entries` / `lists` are unaffected; on real app screens the raw tree typically dominates the payload."
    )
    public var noRaw: Bool = false

    @Flag(name: .customLong("include-offscreen"), help: "Include elements whose bounds fall outside the screen (default: filter them out).")
    public var includeOffscreen: Bool = false

    public init() {}

    public typealias ExecutionResult = DescribeUIResult

    public var simulatorUDIDForDaemon: String? { device.resolved }

    public mutating func resolveDeferredArguments() throws {
        try device.resolve()
    }

    public func execute() async throws -> ExecutionResult {
        try Self.performDescribeUI(
            udid: device.resolved,
            includeOffscreen: includeOffscreen,
            // `raw` adds ~50–200 KB to the encoded envelope; only pay
            // the cost when the caller will actually see it.
            includeRaw: jsonOutput && !noRaw,
            compactListRows: !jsonOutput
        )
    }

    public func format(_ result: ExecutionResult) -> CommandOutput {
        .raw(result.outline)
    }

    /// Reusable Android describe-ui entry point. Top-level
    /// cross-platform `DescribeUI` forwards here for Android UDIDs so
    /// both `sim-use android describe-ui` and `sim-use describe-ui`
    /// share one body. Symmetric to `AndroidTapCommand.performTap`.
    public static func performDescribeUI(
        udid: String,
        includeOffscreen: Bool,
        includeRaw: Bool,
        controller: AndroidDeviceController = AndroidDeviceController()
    ) throws -> DescribeUIResult {
        try performDescribeUI(
            udid: udid, includeOffscreen: includeOffscreen, includeRaw: includeRaw,
            compactListRows: false, controller: controller
        )
    }

    package static func performDescribeUI(
        udid: String,
        includeOffscreen: Bool,
        includeRaw: Bool,
        compactListRows: Bool,
        controller: AndroidDeviceController = AndroidDeviceController()
    ) throws -> DescribeUIResult {
        let opts = AndroidOutlineRenderer.RendererOptions(
            filterOffscreen: !includeOffscreen, compactListRows: compactListRows
        )
        let frame = try readForUI { try controller.observe(serial: udid, options: opts) }
        return try controller.result(for: frame, serial: udid, includeRaw: includeRaw, writeCache: true)
    }

    // The first read can show just the WebView even after page layout.
    // Keep these polls out of action verification, wait and settle.
    static func readForUI(
        observe: () throws -> AndroidDeviceController.Observation,
        poll: (TimeInterval) -> Void = HostWait.blockingPoll
    ) throws -> AndroidDeviceController.Observation {
        var frame = try observe()
        guard let bounds = frame.emptyWebView else { return frame }
        let package = frame.root.package
        for _ in 0..<3 {
            poll(0.2)
            frame = try observe()
            if frame.emptyWebView != bounds || frame.root.package != package { break }
        }
        return frame
    }
}