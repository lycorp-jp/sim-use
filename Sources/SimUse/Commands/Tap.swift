// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import DeviceInputProtocol
import Foundation
import SimUseCore
import AndroidBackend
import iOSSimBackend
import iOSDeviceBackend

/// Top-level cross-platform `tap` verb. Owns the verb-specific flag
/// surface, resolves the target platform via `PlatformRouter`, then
/// delegates the actual work to the per-backend command struct
/// (`IOSSimTapCommand` for iOS UDIDs, `AndroidTapCommand.performTap`
/// for Android serials). Shared flag groups (`DeviceOptions`,
/// `JSONOutputOptions`) live in `SimUseCore/Options/` so the
/// declaration is identical to the one consumed by `sim-use ios tap`.
struct Tap: SimUseExecutableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Tap on a specific point on the screen, or locate an element by accessibility and tap it.",
        discussion: """
        Workflow: run `sim-use describe-ui` first to capture an
        outline of the current screen — every visible element gets an
        `@N` alias and (when applicable) a `#N` / `#N@M` list-cell
        alias. Then pass that alias positionally to `tap`. The
        snapshot is cached at `~/.sim-use/<udid>/last-outline.json`;
        re-run `describe-ui` whenever the UI changes (after a
        navigation, scroll, modal open / close).

        Targeting forms, in rough order of preference:
          1. Positional alias (`@N`, `#N`, `#N@M`) — verifies the last
             outline entry against the live UI. If the target is
             ambiguous, re-run `ui` and choose a fresh alias.
          2. `#<id>` positional alias — resolves the literal
             AXUniqueId / Android resource-id short-name against a
             fresh AX tree. Use when the UI may have shifted since
             the last `describe-ui`.
          3. `--id` / `--label` / `--value` selectors — same fresh-AX
             path; pick by accessibility identifier, label, or value.
             Combine with `--element-type` and `--frame` to
             disambiguate when multiple elements match.
          4. `--label-contains` / `--label-regex` — substring / ICU
             regex over AXLabel. Use when labels carry dynamic state
             (counters, timestamps).
          5. Raw coordinates (`--point x,y` or `-x` / `-y`) — last
             resort, no a11y resolution. Fragile to layout changes.

        On no-match or multi-match, `--json` errors include a `hint`
        field listing candidate labels so an agent can re-target
        without re-running `describe-ui`.

        Works on both iOS Simulators and connected Android devices;
        the UDID shape (UUID vs adb serial) decides the backend.

        Examples:
          sim-use describe-ui                                          # populate the outline cache first
          sim-use tap @5                                               # 5th outline entry (cache-backed)
          sim-use tap '#3'                                             # 3rd cell of the dominant list (quote # to escape shell)
          sim-use tap '#2@2'                                           # 2nd cell of the 2nd detected list
          sim-use tap '#settingsButton'                                # AXUniqueId via live AX tree
          sim-use tap --label "Photos"                                 # exact AXLabel
          sim-use tap --label-contains "Reply" --element-type Button   # substring + type filter
          sim-use tap --label-regex '^Reply [0-9]+$'                   # anchored ICU regex over AXLabel
          sim-use tap -x 540 -y 1268                                   # raw coordinates (last resort)
          sim-use tap --point 540,1268                                 # same, coordinate-pair form
          sim-use tap -x 540 -y 200 --coordinate-space ui              # outline (visual-space) coordinates on a rotated device
          sim-use tap @7 --expect "Order placed"                       # one tap, and confirm that this name appears
          sim-use tap @7 --expect-gone "New order"                     # one tap, and confirm that the old page is gone
          sim-use tap @11 --duration 0                                 # one combined HID event, without the default hold of 0.03 s
        """
    )

    @Argument(help: ArgumentHelp(
        "Shortcut alias for the element to tap. `@N` selects the N-th entry of the most recent `describe-ui` snapshot; `#N` selects the N-th cell of the dominant detected list; `#N@M` selects the N-th cell of the M-th list (1-indexed, M=1 = dominant); `#<id>` resolves an AXUniqueId via the live AX tree. Exclusive with --point/-x/-y and --id/--label/--value.",
        valueName: "alias"
    ))
    var alias: String?

    @OptionGroup var targeting: TapTargetingOptions

    @Option(
        name: .customLong("duration"),
        help: ArgumentHelp(
            "How long to hold the touch between down and up in seconds. Default for a single-finger tap on an iOS simulator: 0.03, because controls such as UISwitch (`CheckBox` in the outline) ignore a touch that is down for no time. Pass 0 for a single combined HID event."
        )
    )
    var duration: Double?

    @OptionGroup var timing: TapTimingOptions

    @OptionGroup var multiTouch: MultiTouchOptions

    @OptionGroup var deepRead: DeepReadOptions

    @OptionGroup var settle: SettleOptions

    @OptionGroup var expect: ExpectOptions

    @OptionGroup var device: DeviceOptions

    @OptionGroup var json: JSONOutputOptions

    var jsonOutput: Bool { json.enabled }

    mutating func resolveDeferredArguments() throws {
        try device.resolve(allowPhysical: true)
    }

    var simulatorUDIDForDaemon: String? { device.resolved }

    typealias ExecutionResult = IOSSimTapCommand.ExecutionResult

    /// Same shared group validators as `IOSSimTapCommand.validate()` —
    /// ArgumentParser does not auto-validate nested option groups, so
    /// these explicit calls are load-bearing (`TapValidationParityTests`
    /// pins that every surface makes them).
    func validate() throws {
        try targeting.validate(alias: alias)
        try timing.validate()
        try TapTimingOptions.validateDuration(duration)
        try multiTouch.validate()
        try expect.validate(settle: settle)
    }

    func execute() async throws -> ExecutionResult {
        switch PlatformRouter.resolve(udid: device.resolved) {
        case .android:
            return try await executeAndroid()
        case .iOSDevice:
            return try await executeIOSDevice()
        case .iOSSim, .none:
            // .none here means the UDID didn't match either platform
            // shape; defer to iOS so the existing "not booted /
            // not found" message surfaces (preserving pre-refactor
            // error UX for typo UDIDs).
            return try await executeIOSSim()
        }
    }

    func format(_ result: ExecutionResult) -> CommandOutput {
        .line(result.outputText)
    }

    /// Forward to the iOS Simulator backend through its typed executor
    /// entry point — the parsed groups are handed over as values, so no
    /// backend command instance is hand-built and there is no per-field
    /// copy to forget (#42). Validation has already passed on this
    /// struct; `performTap` does not re-run it.
    private func executeIOSSim() async throws -> ExecutionResult {
        try await IOSSimTapCommand.performTap(
            alias: alias,
            targeting: targeting,
            timing: timing,
            duration: duration,
            multiTouch: multiTouch,
            device: device,
            json: json,
            settle: settle,
            expectation: expect.expectation,
            deepRead: deepRead.mode,
            touch: .activation
        )
    }

    /// Forward to the Android backend. Symmetric to `executeIOSSim` —
    /// constructs the AndroidBackend selector from the resolved flags
    /// and routes through `AndroidTapCommand.performTap`, the same
    /// entry point used by the explicit `sim-use android tap` form.
    /// Coordinates are rounded to the nearest pixel rather than
    /// truncated toward zero — `Int(199.9)` is 199 (one pixel off
    /// the user's intent) whereas `Int(199.9.rounded())` is 200. The
    /// iOS path keeps fractional coords natively so only the Android
    /// branch needs the explicit round.
    private func executeAndroid() async throws -> ExecutionResult {
        let frameFilter: SelectorFrameFilter? = {
            guard !targeting.frameSpecs.isEmpty else { return nil }
            return (try? SelectorFrameFilter(specs: targeting.frameSpecs))
        }()
        let selector = AndroidSelector(
            id: targeting.elementID,
            label: targeting.elementLabel,
            labelContains: targeting.labelContains,
            labelRegex: targeting.labelRegex,
            value: targeting.elementValue,
            valueContains: nil,
            valueRegex: nil,
            elementType: targeting.elementType,
            frame: frameFilter
        )
        let explicit = try TapCoordinateResolver.resolve(x: targeting.pointX, y: targeting.pointY, point: targeting.point)
        let watch = AndroidActionSettle.begin(udid: device.resolved, options: settle)
        let expecting = try watch?.expect(expect.expectation)
        let result = try AndroidTapCommand.performTap(
            udid: device.resolved,
            alias: alias,
            x: explicit.map { Int($0.x.rounded()) },
            y: explicit.map { Int($0.y.rounded()) },
            selector: selector,
            duration: duration,
            multiTouch: multiTouch
        )
        var execution = ExecutionResult(x: Double(result.x), y: Double(result.y))
        let observation = await watch?.observe(expecting: expecting)
        execution.settle = observation
        execution.expect = observation.flatMap { expecting?.result($0) }
        return execution
    }

    /// Physical-iOS dispatch: a point and an element both get a touch from
    /// `IOSDeviceInput`. Everything that a physical device cannot honour
    /// rejects up front via the decision table below — before any
    /// device I/O, so a wrong form fails in milliseconds, not after a
    /// read of the screen. `--pre-delay` / `--post-delay` are plain
    /// waits and are honoured like on the other platforms.
    private func executeIOSDevice() async throws -> ExecutionResult {
        if let rejection = Self.physicalFormRejection(
            alias: alias,
            targeting: targeting,
            duration: duration,
            timing: timing,
            multiTouch: multiTouch,
            expectation: expect.expectation
        ) {
            throw rejection
        }
        if let point = try TapCoordinateResolver.resolve(x: targeting.pointX, y: targeting.pointY, point: targeting.point) {
            return try await Self.tapOnIOSDevice(point, hold: duration, timing: timing, udid: device.resolved)
        }
        let query: AccessibilityQuery
        if let alias {
            guard case .id(let value) = OutlineAliasResolver.parse(alias) else {
                // The reject table already caught @N / #N / #N@M; what
                // remains is a token parse() cannot read at all.
                throw CLIError(errorDescription: "Positional target '\(alias)' is not a valid alias. On physical iOS devices use the literal `#<id>` shown in `sim-use ui`, or --label / --label-contains.")
            }
            query = .id(value)
        } else if let named = AccessibilityQuery(targeting) {
            query = named
        } else {
            throw CLIError(errorDescription: "Unexpected state: no coordinates and no element query.")
        }
        if let preDelay = timing.preDelay, preDelay > 0 {
            try await HostWait.pause(for: .seconds(preDelay))
        }
        let result = try await Self.tapOnIOSDevice(query, targeting: targeting, udid: device.resolved)
        if let postDelay = timing.postDelay, postDelay > 0 {
            try await HostWait.pause(for: .seconds(postDelay))
        }
        return result
    }

    /// Sends a touch to the element, after the device confirms that the
    /// element is at the touch point. Where the positions or the input are not
    /// available, the element gets the accessibility action instead.
    private static func tapOnIOSDevice(
        _ query: AccessibilityQuery, targeting: TapTargetingOptions, udid: String
    ) async throws -> ExecutionResult {
        do {
            var chosen: TouchTarget?
            let (_, hit) = try await DeviceScreenReader.read(udid: udid) { snapshot in
                let target = try TouchTarget(
                    roots: JSONDecoder().decode([AccessibilityElement].self, from: snapshot.elements), query: query, targeting: targeting)
                chosen = target
                return target.point
            }
            guard let target = chosen else { throw CLIError(errorDescription: "Unexpected state: no element was chosen.") }
            let found = try target.check(hit: hit.map { try JSONDecoder().decode(AccessibilityElement.self, from: $0) })
            let sent = try await IOSDeviceInput.send(.tap(DevicePoint(x: target.point.x, y: target.point.y), hold: nil), udid: udid)
            return ExecutionResult(
                x: target.point.x, y: target.point.y, element: target.element,
                commandAdvisory: CommandAdvisory.merged([found, sent].compactMap { $0 }))
        } catch let unavailable as DeviceScreenReader.Unavailable {
            return try await activateOnIOSDevice(query, targeting: targeting, udid: udid, reason: unavailable.reason)
        } catch let error as IOSDeviceInputError where error.isHostUnable {
            return try await activateOnIOSDevice(query, targeting: targeting, udid: udid, reason: error.localizedDescription)
        }
    }

    private static func activateOnIOSDevice(
        _ query: AccessibilityQuery, targeting: TapTargetingOptions, udid: String, reason: String
    ) async throws -> ExecutionResult {
        let selector = try activationSelector(query, hasFrame: !targeting.frameSpecs.isEmpty, reason: reason)
        let result = try await IOSDeviceCommand.Tap.performTap(
            udid: udid, identifier: selector.identifier, label: selector.label, labelContains: selector.labelContains,
            elementType: targeting.elementType)
        var execution = ExecutionResult(
            action: result.action, role: result.role, label: result.label, identifier: result.identifier)
        execution.commandAdvisory = CommandAdvisory(
            kind: .activatedWithoutTouch, message: "The element got an accessibility action and not a touch. \(reason)")
        return execution
    }

    /// What the accessibility action can find: an identifier or a label.
    static func activationSelector(
        _ query: AccessibilityQuery, hasFrame: Bool, reason: String
    ) throws -> (identifier: String?, label: String?, labelContains: String?) {
        switch query {
        case .id(let value) where !hasFrame: return (value, nil, nil)
        case .label(let value) where !hasFrame: return (nil, value, nil)
        case .labelContains(let value) where !hasFrame: return (nil, nil, value)
        default:
            throw TargetCapabilityError.physicalIOS(
                verb: "tap --value/--label-regex/--frame",
                reason: "it needs a read with positions and a touch, which are not available. \(reason)",
                alternative: "Use `#<id>`, --label, or --label-contains without --frame.")
        }
    }

    static func tapOnIOSDevice(
        _ point: CoordinatePair, hold: Double?, timing: TapTimingOptions, udid: String
    ) async throws -> ExecutionResult {
        if let preDelay = timing.preDelay, preDelay > 0 {
            try await HostWait.pause(for: .seconds(preDelay))
        }
        let advisory = try await IOSDeviceInput.send(.tap(DevicePoint(x: point.x, y: point.y), hold: hold), udid: udid)
        if let postDelay = timing.postDelay, postDelay > 0 {
            try await HostWait.pause(for: .seconds(postDelay))
        }
        return ExecutionResult(x: point.x, y: point.y, kind: "physical", commandAdvisory: advisory)
    }

    static func nativeSpaceRejection(verb: String) -> TargetCapabilityError {
        .physicalIOS(
            verb: "\(verb) --coordinate-space native",
            reason: "points there are always in the present orientation of the screen.",
            alternative: "Drop --coordinate-space."
        )
    }

    /// The decision table for tap forms on physical iOS: a point with an
    /// optional --duration, `#<id>` (positional or --id), --label /
    /// --label-contains, and --element-type route; every other form promises
    /// cache or resolver semantics the audit channel cannot provide.
    /// Static and pure so tests pin the whole table without a device.
    static func physicalFormRejection(
        verb: String = "tap",
        alias: String?,
        targeting: TapTargetingOptions,
        duration: Double?,
        timing: TapTimingOptions,
        multiTouch: MultiTouchOptions,
        expectation: ActionExpectation? = nil
    ) -> TargetCapabilityError? {
        if targeting.coordinateSpace == .native { return Self.nativeSpaceRejection(verb: verb) }
        if multiTouch.fingers > 1 || multiTouch.x2 != nil || multiTouch.y2 != nil {
            return .physicalIOS(
                verb: "\(verb) --fingers/--x2/--y2",
                reason: "an input there has one finger.",
                alternative: "Give one point with `-x`/`-y`."
            )
        }
        if let duration {
            if !targeting.hasExplicitCoordinates {
                return .physicalIOS(
                    verb: "\(verb) --duration with an element",
                    reason: "the audit channel's only exposed action is Activate — there is no press-duration control.",
                    alternative: "Give the point: `sim-use long-press -x <x> -y <y>`. Find it in a screenshot: point = pixel / scale."
                )
            }
            if let rejection = Self.durationRejection(verb: verb, duration) { return rejection }
        }
        if timing.waitTimeout > 0 {
            return .physicalIOS(
                verb: "\(verb) --wait-timeout",
                reason: "element polling would re-read the multi-second device tree on every tick.",
                alternative: "Re-run the tap after the UI settles (a full tree read costs seconds on this channel)."
            )
        }
        if expectation != nil {
            return .physicalIOS(
                verb: "\(verb) --expect",
                reason: "one read of the device tree takes seconds on this channel, too long to watch for the result of a tap.",
                alternative: "Run the tap without --expect options, then read the screen with `sim-use ui`."
            )
        }
        switch alias.flatMap(OutlineAliasResolver.parse) {
        case .at:
            return .physicalIOS(
                verb: "\(verb) @N",
                reason: "element handles expire between processes on this channel, so cached outline aliases cannot be replayed.",
                alternative: "Use the stable `#<id>` shown in `sim-use ui`, or --label."
            )
        case .list:
            return .physicalIOS(
                verb: "\(verb) #N / #N@M",
                reason: "list-cell aliases come from the frame-based list detector, and the accessibility audit channel exposes no frames.",
                alternative: "Use the literal `#<id>` shown in `sim-use ui`, or --label / --label-contains."
            )
        case .id, .none:
            return nil
        }
    }

    static func durationRejection(verb: String, _ duration: Double?) -> TargetCapabilityError? {
        guard let duration, duration >= IOSDeviceInput.maximumDuration else { return nil }
        return .physicalIOS(
            verb: "\(verb) --duration \(duration)",
            reason: "one input there must be shorter than \(Int(IOSDeviceInput.maximumDuration)) seconds.",
            alternative: "Use a shorter --duration."
        )
    }
}
