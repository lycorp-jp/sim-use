// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

public enum AXCachePolicy: String, CaseIterable, ExpressibleByArgument, Sendable {
    case perBatch
    case perStep
    case none
}

public enum TypeSubmissionMode: String, CaseIterable, ExpressibleByArgument, Sendable {
    case chunked
    case composite
}

@MainActor
public final class BatchContext {
    /// Fetches the AX tree for a UDID. Injectable so the cache policy
    /// semantics can be unit-tested without a booted simulator.
    public typealias ElementFetcher = @MainActor (String, SimUseLogger) async throws -> [AccessibilityElement]

    public let simulatorUDID: String
    public let axCachePolicy: AXCachePolicy
    public let typeSubmissionMode: TypeSubmissionMode
    public let typeChunkSize: Int
    public let waitTimeout: TimeInterval
    public let pollInterval: TimeInterval
    /// How long a target must stay at one place before a step taps it (see `TargetRest`).
    let quiet: TimeInterval
    /// How long a target may keep moving before the step fails.
    let restLimit: TimeInterval

    /// Computes the orientation calibration for a fetched tree.
    /// Injectable so batch calibration semantics (once per run) can be
    /// unit-tested without a booted simulator.
    public typealias Calibrator = @MainActor (String, [AccessibilityElement], SimUseLogger) async -> OrientationCalibration

    private let fetchOverride: ElementFetcher?
    private let deepRead: DeepReadMode
    private let calibrator: Calibrator
    var webCheck: WebTargetCheck?
    private var cachedRoots: [AccessibilityElement]?
    /// Reads of the screen so far. A step that used the cached snapshot leaves it unchanged.
    private(set) var readCount = 0
    /// Whether a step of this batch has sent input, so the screen can be moving.
    private(set) var hasSentInput = false
    /// One calibration per batch run: a batch is a single command
    /// execution, and per-command is the calibration cache boundary.
    private var cachedCalibration: OrientationCalibration?
    /// 1-based step number, advanced by `beginStep()`. Used to prefix
    /// recorded advisories so a multi-step run says which step warned
    /// (matching the "Step N failed" convention of the error path).
    private var currentStepNumber = 0
    /// Command advisories recorded while converting steps (e.g. a tap
    /// selector resolving to a near-full-screen element). Collected here
    /// because `BatchPrimitive`s carry only HID work — the batch command
    /// merges these into its `ExecutionResult` after the run.
    public private(set) var commandAdvisories: [CommandAdvisory] = []

    public init(
        simulatorUDID: String,
        axCachePolicy: AXCachePolicy,
        typeSubmissionMode: TypeSubmissionMode,
        typeChunkSize: Int,
        waitTimeout: TimeInterval = 0,
        pollInterval: TimeInterval = 0.25,
        quiet: TimeInterval = IOSSimWaitCommand.defaultQuiet,
        restLimit: TimeInterval? = nil,
        deepRead: DeepReadMode = .off,
        fetchElements: ElementFetcher? = nil,
        calibrator: @escaping Calibrator = { udid, roots, logger in
            await OrientationCalibrator.calibrate(udid: udid, roots: roots, logger: logger)
        }
    ) {
        self.simulatorUDID = simulatorUDID
        self.axCachePolicy = axCachePolicy
        self.typeSubmissionMode = typeSubmissionMode
        self.typeChunkSize = typeChunkSize
        self.waitTimeout = waitTimeout
        self.pollInterval = pollInterval
        self.quiet = quiet
        self.restLimit = restLimit ?? max(TargetRest.defaultLimit, waitTimeout)
        self.fetchOverride = fetchElements
        self.deepRead = deepRead
        self.calibrator = calibrator
    }

    /// Marks a step boundary. `.perStep` drops its snapshot here so the
    /// next selector resolution refetches; `.perBatch` keeps the snapshot
    /// for the whole run and `.none` never caches in the first place.
    public func beginStep() {
        currentStepNumber += 1
        if axCachePolicy == .perStep {
            cachedRoots = nil
        }
    }

    /// Call before the primitives of a step run: a step that fails can have sent a part of them.
    public func willRun(_ primitives: [BatchPrimitive]) {
        let isOnlySleep = primitives.allSatisfy { if case .hostSleep = $0 { true } else { false } }
        if !isOnlySleep { hasSentInput = true }
    }

    /// Forgets the snapshot, so that the next step reads the screen again.
    func discardSnapshot() {
        cachedRoots = nil
    }

    /// Record a per-command advisory raised while converting the current
    /// step, prefixed with the step number when the run has entered one.
    public func recordAdvisory(_ advisory: CommandAdvisory) {
        let message = currentStepNumber > 0
            ? "Step \(currentStepNumber): \(advisory.message)"
            : advisory.message
        commandAdvisories.append(CommandAdvisory(kind: advisory.kind, message: message))
    }

    private func fetchElements(_ udid: String, _ logger: SimUseLogger) async throws -> [AccessibilityElement] {
        if let fetchOverride { return try await fetchOverride(udid, logger) }
        let result = try await AccessibilityFetcher.fetchAccessibilityInfo(
            for: udid, logger: logger, includeRaw: false, deepRead: deepRead)
        let roots = try AccessibilityFetcher.roots(of: result)
        webCheck = result.webCheck
        return roots
    }

    /// Returns the AX roots honouring the cache policy. `forceRefresh`
    /// bypasses the cache and, for caching policies, replaces it — so a
    /// `--wait-timeout` poll tick propagates the fresh snapshot to later
    /// resolutions instead of resurrecting the stale one.
    public func accessibilityRoots(logger: SimUseLogger, forceRefresh: Bool = false) async throws -> [AccessibilityElement] {
        switch axCachePolicy {
        case .none:
            readCount += 1
            return try await fetchElements(simulatorUDID, logger)
        case .perStep, .perBatch:
            if !forceRefresh, let cachedRoots {
                return cachedRoots
            }
            readCount += 1
            let roots = try await fetchElements(simulatorUDID, logger)
            cachedRoots = roots
            return roots
        }
    }

    /// Returns the batch-wide orientation calibration, computing it
    /// lazily on the first AX-resolved step. A calibration advisory is
    /// recorded once at compute time — the run warns a single time, not
    /// on every step that reuses the cached result.
    public func orientationCalibration(roots: [AccessibilityElement], logger: SimUseLogger) async -> OrientationCalibration {
        if let cachedCalibration {
            return cachedCalibration
        }
        let calibration = await calibrator(simulatorUDID, roots, logger)
        cachedCalibration = calibration
        if let advisory = calibration.advisory {
            recordAdvisory(advisory)
        }
        return calibration
    }

    /// Batch-wide calibration for steps whose coordinates run in ui
    /// space (directional gesture presets, `--coordinate-space ui`).
    /// An unreachable AX tree degrades to an identity dispatch with a
    /// recorded advisory instead of failing the whole batch.
    public func uiSpaceCalibration(fallbackMessage: String, logger: SimUseLogger) async -> OrientationCalibration {
        if let roots = try? await accessibilityRoots(logger: logger) {
            return await orientationCalibration(roots: roots, logger: logger)
        }
        recordAdvisory(CommandAdvisory(
            kind: .orientationCalibrationFallback,
            message: fallbackMessage
        ))
        return .identity()
    }
}
