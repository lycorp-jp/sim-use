// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// iOS Simulator backend for the `batch` verb. iOS-only — the batch
/// runner shares an iOS HID session across steps to amortise per-event
/// cost. Android steps each round-trip through the bridge over
/// `adb forward`, so batching saves nothing and the iOS-specific
/// session plumbing has no Android equivalent. Reach via
/// `sim-use ios batch` only.
public struct IOSSimBatchCommand: SimUseExecutableCommand {
    public struct ExecutionResult: Codable, CommandAdvisoryProviding {
        public let stepsExecuted: Int
        /// Merged advisories recorded while resolving selector-based
        /// steps (see `BatchContext.recordAdvisory`). Hoisted to the
        /// envelope's top-level `advisory` key; excluded from the
        /// encoded `data` payload via `CodingKeys` per the
        /// `CommandAdvisoryProviding` contract.
        public var commandAdvisory: CommandAdvisory? = nil
        /// What the screen did after the last step. Nil with `--no-wait`.
        public var settle: ActionObservation? = nil

        public init(stepsExecuted: Int, commandAdvisory: CommandAdvisory? = nil) {
            self.stepsExecuted = stepsExecuted
            self.commandAdvisory = commandAdvisory
        }

        private enum CodingKeys: String, CodingKey { case stepsExecuted, settle }
    }

    public static let configuration = CommandConfiguration(
        commandName: "batch",
        abstract: "Execute ordered interaction steps using one iOS simulator/HID session.",
        discussion: """
        Batch executes multiple interaction steps in one command to reduce overhead.
        Steps are executed in order. A transient boot-readiness failure does
        not automatically replay the batch: earlier steps may have completed.
        Inspect the UI before an explicit retry, including with --continue-on-error.

        Supported step commands:
          tap, swipe, gesture, touch, type, paste, button, key, key-sequence, key-combo

        Batch-only pseudo-step:
          sleep <seconds>

        A tap by name after an earlier step waits until its target stays at one
        place for half a second, because the screen can still be moving. A target
        that keeps moving for 3 s (or --wait-timeout, when longer) fails the step.
        A target from the reused snapshot (--ax-cache perBatch) is not checked.

        Notes on `paste` inside batch:
          * Uses the standalone verified clipboard and native menu path.
            Default, --replace and targeted --via-menu forms are supported.
            Focus the field first, or supply a --via-menu target.
          * `--stdin` is rejected. Pass text inline (`paste 'hello'`) or
            via `--file <path>`.

        Examples:
          sim-use ios batch --udid SIMULATOR_UDID --step "tap --id BackButton" --step "type 'hello'"
          sim-use ios batch --udid SIMULATOR_UDID --file steps.txt
          cat steps.txt | sim-use ios batch --udid SIMULATOR_UDID --stdin
        """
    )

    @OptionGroup public var device: DeviceOptions

    @OptionGroup public var settle: SettleOptions

    @OptionGroup public var deepRead: DeepReadOptions

    @Option(name: .customLong("step"), help: "Step to execute. Repeat for multiple steps.")
    public var steps: [String] = []

    @Option(name: .customLong("file"), help: "Read steps from a file (one step per line).")
    public var file: String?

    @Flag(name: .customLong("stdin"), help: "Read steps from stdin (one step per line).")
    public var useStdin: Bool = false

    @Option(name: .customLong("ax-cache"), help: "Accessibility snapshot cache policy for selector-based taps: perBatch reuses one snapshot for the whole run, perStep refetches at each step, none never caches. --wait-timeout polling always refetches.")
    public var axCachePolicy: AXCachePolicy = .perBatch

    @Option(name: .customLong("type-submission"), help: "Type step submission mode.")
    public var typeSubmissionMode: TypeSubmissionMode = .chunked

    @Option(name: .customLong("type-chunk-size"), help: "Maximum HID events per chunk when type-submission is chunked.")
    public var typeChunkSize: Int = 200

    @Flag(name: .customLong("continue-on-error"), help: "Continue executing later steps even if one step fails.")
    public var continueOnError: Bool = false

    @Option(name: .customLong("wait-timeout"), help: "Maximum seconds to poll for selector-based elements before failing (0 = no waiting).")
    public var waitTimeout: Double = 0

    @Option(name: .customLong("poll-interval"), help: "Seconds between accessibility tree polls when --wait-timeout is active.")
    public var pollInterval: Double = 0.25

    @Flag(name: .customLong("verbose"), help: "Enable verbose logging to stderr.")
    public var verbose: Bool = false

    @OptionGroup public var json: JSONOutputOptions

    public var jsonOutput: Bool { json.enabled }

    public init() {}

    public mutating func resolveDeferredArguments() throws {
        if let arg = try DeviceOptions.selectExplicit(device: device.device, udid: device.udid),
           PlatformRouter.looksLikeAndroid(arg) {
            // `batch` shares an iOS HID session across steps; there is
            // no Android equivalent (every Android step round-trips
            // through the bridge over `adb forward` and can be issued
            // as a standalone `sim-use` invocation). Reject the UDID at
            // parse/resolve time so an Android caller doesn't fall
            // into the daemon spawn path with an opaque "not found"
            // error.
            //
            // CLIError so the message survives our run() catch — see
            // IOSSimKeyCommand for the rationale.
            throw CLIError(errorDescription:
                """
                `batch` is not supported on Android (\(arg)). The batch runner shares an iOS \
                HID session across steps to amortise per-event cost — Android steps each \
                round-trip through the bridge over `adb forward`, so batching saves nothing \
                and the iOS-specific session plumbing has no Android equivalent. Run the \
                steps as separate `sim-use` invocations instead, e.g. `sim-use tap … && \
                sim-use type … && sim-use button back`.
                """
            )
        }
        try device.resolve()
    }

    public var simulatorUDIDForDaemon: String? { device.resolved }
    public var daemonAllowsTransientRetry: Bool { false }

    // The daemon runs with stdin on /dev/null (LINEIOS-216940) and in its
    // own working directory, so `--stdin` and a relative `--file` cannot
    // be read there. Read them here and forward the steps as `--step`.
    // Running in-process instead drops every touch on the CoreDevice
    // (dtuhidd) HID transport; see `DaemonInlineInput`.
    public func daemonArguments(from arguments: [String]) throws -> [String] {
        guard useStdin || file != nil else { return arguments }
        return try Self.inliningSteps(readStepSource(), into: arguments)
    }

    /// `arguments` without `--stdin` / `--file`, plus one `--step` per
    /// executable line of `rawLines`. The `=` form keeps a step from being
    /// parsed as an option.
    static func inliningSteps(_ rawLines: [String], into arguments: [String]) throws -> [String] {
        let stepLines = executableStepLines(rawLines)
        guard !stepLines.isEmpty else {
            throw CLIError(errorDescription: "No executable steps found.")
        }
        let withoutSource = DaemonInlineInput.removingOption(
            "file",
            from: DaemonInlineInput.removingFlag("stdin", from: arguments)
        )
        return DaemonInlineInput.insertingOptions(stepLines.map { "--step=\($0)" }, into: withoutSource)
    }

    public func validate() throws {
        try Self.validateOptions(
            steps: steps,
            file: file,
            useStdin: useStdin,
            typeChunkSize: typeChunkSize,
            waitTimeout: waitTimeout,
            pollInterval: pollInterval
        )
    }

    public static func validateOptions(
        steps: [String],
        file: String?,
        useStdin: Bool,
        typeChunkSize: Int,
        waitTimeout: Double,
        pollInterval: Double
    ) throws {
        let sourceCount = [!steps.isEmpty, file != nil, useStdin].filter { $0 }.count
        guard sourceCount == 1 else {
            throw ValidationError("Specify exactly one step source: --step, --file, or --stdin.")
        }

        guard typeChunkSize > 0 else {
            throw ValidationError("--type-chunk-size must be greater than 0.")
        }

        guard waitTimeout >= 0 else {
            throw ValidationError("--wait-timeout must be non-negative.")
        }

        if waitTimeout > 0 {
            guard pollInterval > 0 else {
                throw ValidationError("--poll-interval must be greater than 0 when --wait-timeout is active.")
            }
        }
    }

    public func execute() async throws -> ExecutionResult {
        let logger = SimUseLogger(writeToStdErr: verbose)
        try await setup(logger: logger)
        try await performGlobalSetup(logger: logger)

        let stepLines = try loadStepLines()
        if stepLines.isEmpty {
            // CLIError because this throw is reached from `execute()`,
            // whose error path is the SimUseExecutableCommand.run()
            // catch — ValidationError there degrades to the opaque
            // NSError bridge wrapper. See IOSSimKeyCommand for the
            // full rationale.
            throw CLIError(errorDescription: "No executable steps found.")
        }

        // Resizable app session (issue #143): touch HID cannot reach the
        // app. Keyboard steps still work, so only a batch that contains a
        // touch step is refused — here, before any step runs, when the
        // session is already known; and again per touch step inside the
        // loop below, for a session the cache had not seen yet.
        if Self.containsTouchStep(stepLines) {
            try await RoutingDisplayGuard.assertTouchInputReachesApp(udid: device.resolved, verb: "batch", logger: logger)
        }

        // The caller's last read, before anything is sent. The screen is
        // watched once, after the last step.
        let watch = IOSSimActionSettle.begin(udid: device.resolved, options: settle)

        let context = await MainActor.run {
            BatchContext(
                simulatorUDID: device.resolved,
                axCachePolicy: axCachePolicy,
                typeSubmissionMode: typeSubmissionMode,
                typeChunkSize: typeChunkSize,
                waitTimeout: waitTimeout,
                pollInterval: pollInterval,
                deepRead: deepRead.mode(afterLastReadOf: device.resolved)
            )
        }

        let session = try await HIDInteractor.makeSession(for: device.resolved, logger: logger)
        let runner = await MainActor.run { BatchPlanRunner(session: session, logger: logger) }

        var failures: [String] = []

        for (index, line) in stepLines.enumerated() {
            var stepName = "<unparsed>"
            do {
                // Step boundary: `--ax-cache perStep` invalidates its
                // snapshot here so selector taps see the current UI.
                await context.beginStep()
                let tokens = try ShellTokenizer.tokenize(line)
                stepName = tokens.first ?? "<empty>"
                let primitives = try await BatchStepParser.parseStepTokens(
                    tokens,
                    globalUDID: device.resolved,
                    context: context,
                    logger: logger
                )
                // Per-step session gate (review finding R150-02): parsing a
                // selector step fetched a tree, which may have refreshed a
                // cached "no session" into an active one, and a long batch
                // outlives the 5 s TTL. Cache hit otherwise. Checked after
                // parsing and before dispatch, so a refused step sends
                // nothing.
                if let kind = tokens.first.flatMap(BatchStepKind.init(rawValue:)), Self.touchStepKinds.contains(kind) {
                    try await RoutingDisplayGuard.assertTouchInputReachesApp(udid: device.resolved, verb: "batch", logger: logger)
                }
                await context.willRun(primitives)
                try await runner.run(BatchPlan(primitives: primitives))
            } catch let refusal as any RoutingDisplayRefusal where !continueOnError {
                // Unchanged, so the hint reaches the error envelope; the
                // message already names the batch.
                throw refusal
            } catch {
                if continueOnError {
                    failures.append("Step \(index + 1) failed: [\(stepName)] -> \(error.localizedDescription)")
                } else {
                    throw CLIError(errorDescription: "Step \(index + 1) failed: [\(stepName)]\n\(error.localizedDescription)")
                }
            }
        }

        if !failures.isEmpty {
            let failureMessage = failures.joined(separator: "\n")
            throw CLIError(errorDescription: "Batch completed with \(failures.count) failure(s):\n\(failureMessage)")
        }

        let advisories = await MainActor.run { context.commandAdvisories }
        var result = ExecutionResult(
            stepsExecuted: stepLines.count,
            commandAdvisory: CommandAdvisory.merged(advisories)
        )
        // The changed lines would carry text a step entered back.
        result.settle = await watch?.observe(
            withholdText: Self.containsTextStep(stepLines),
            logger: logger
        )
        return result
    }

    public func format(_ result: ExecutionResult) -> CommandOutput {
        CommandOutput.line("✓ Batch completed successfully (\(result.stepsExecuted) steps)").adding(result.settle)
    }

    /// The step kinds that dispatch touch HID. A line that fails to
    /// tokenize is not counted here; the step loop reports it properly.
    static let touchStepKinds: Set<BatchStepKind> = [.tap, .swipe, .gesture, .touch]

    static func stepKind(of line: String) -> BatchStepKind? {
        guard let first = (try? ShellTokenizer.tokenize(line))?.first else { return nil }
        return BatchStepKind(rawValue: first)
    }

    /// The step kinds that can enter text: a key types a character and
    /// a combination can paste.
    static let textStepKinds: Set<BatchStepKind> = [.type, .paste, .key, .keySequence, .keyCombo]

    static func containsTextStep(_ stepLines: [String]) -> Bool {
        stepLines.contains { stepKind(of: $0).map(textStepKinds.contains) ?? false }
    }

    static func containsTouchStep(_ stepLines: [String]) -> Bool {
        stepLines.contains { stepKind(of: $0).map(touchStepKinds.contains) ?? false }
    }

    private func loadStepLines() throws -> [String] {
        Self.executableStepLines(steps.isEmpty ? try readStepSource() : steps)
    }

    /// Raw lines from `--file` or `--stdin`.
    private func readStepSource() throws -> [String] {
        guard let file else { return readStdinLines() }
        let contents: String
        do {
            contents = try String(contentsOfFile: file, encoding: .utf8)
        } catch {
            // CLIError so the message survives our run() catch — this is
            // reached from execute() or the daemon dispatch, not validate.
            throw CLIError(errorDescription: "Failed to read step file '\(file)': \(error.localizedDescription)")
        }
        return contents.components(separatedBy: .newlines)
    }

    private static func executableStepLines(_ rawLines: [String]) -> [String] {
        rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private func readStdinLines() -> [String] {
        var lines: [String] = []
        while let line = readLine() {
            lines.append(line)
        }
        return lines
    }
}