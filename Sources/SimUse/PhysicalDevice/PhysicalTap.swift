// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import iOSDeviceBackend
import iOSSimBackend
import SimUseCore

/// `tap` and `long-press` on a physical device: finds the element, asks the
/// device who is at the touch point, sends the touch one time, and watches the
/// screen after it.
struct PhysicalTap {
    typealias Result = IOSSimTapCommand.ExecutionResult
    typealias Reader = DeviceScreenReader

    enum Target {
        case point(CoordinatePair)
        case query(AccessibilityQuery)
        case numbered(OutlineCache.Payload.Entry, in: OutlineCache.Payload)
    }

    private struct Choice {
        let target: TouchTarget
        let advisory: CommandAdvisory?
        /// Nil when the element was found without a read of the screen.
        let before: PhysicalScreen?
    }

    let verb: String
    let udid: String
    let target: Target
    let targeting: TapTargetingOptions
    let timing: TapTimingOptions
    let hold: Double?
    let touch: AccessibilityTargetResolver.TouchPolicy
    let settle: SettleOptions
    let expectation: ActionExpectation?

    init(
        verb: String, udid: String, alias: String?, targeting: TapTargetingOptions, timing: TapTimingOptions, hold: Double?,
        touch: AccessibilityTargetResolver.TouchPolicy, settle: SettleOptions, expectation: ActionExpectation?
    ) throws {
        (self.verb, self.udid, self.targeting, self.timing) = (verb, udid, targeting, timing)
        (self.hold, self.touch, self.settle, self.expectation) = (hold, touch, settle, expectation)
        if let alias {
            if case .id(let value) = OutlineAliasResolver.parse(alias) {
                target = .query(.id(value))
            } else {
                let found = try OutlineAliasResolver.resolveWithPayload(alias, udid: udid)
                target = .numbered(found.entry, in: found.payload)
            }
        } else if let point = try TapCoordinateResolver.resolve(x: targeting.pointX, y: targeting.pointY, point: targeting.point) {
            target = .point(point)
        } else if let query = AccessibilityQuery(targeting) {
            target = .query(query)
        } else {
            throw CLIError(errorDescription: "Unexpected state: no coordinates and no element query.")
        }
    }

    func run() async throws -> Result {
        let watch = PhysicalActionSettle.begin(udid: udid, options: settle, expectation: expectation)
        // Before the screen is read: the touch needs the present place.
        try await pause(timing.preDelay)
        if case .point(let point) = target, expectation == nil {
            var result = Result(x: point.x, y: point.y, kind: "physical", commandAdvisory: try await send(point))
            try await pause(timing.postDelay)
            result.settle = await watch?.observe()
            return result
        }
        do {
            return try await Reader.beforeTouch {
                try await Reader.withScreen(of: udid) { try await run(on: $0, watch: watch) }
            }
        } catch let unavailable as Reader.Unavailable {
            return try await activate(reason: unavailable.reason)
        } catch let error as IOSDeviceInputError where error.isHostUnable {
            return try await activate(reason: error.localizedDescription, failure: error)
        }
    }

    private func run(on screen: Reader.Screen, watch: PhysicalActionSettle?) async throws -> Result {
        var result: Result
        let before: PhysicalScreen?
        let point: CoordinatePair
        if case .point(let given) = target {
            before = try await screen.session { try await PhysicalScreen($0.completeSnapshot()) }
            point = given
            result = Result(x: given.x, y: given.y, kind: "physical")
        } else {
            let choice = try await choose(on: screen)
            before = choice.before
            point = choice.target.point
            result = Result(x: point.x, y: point.y, element: choice.target.element, commandAdvisory: choice.advisory)
        }
        // Throws when the screen cannot show the result: nothing is sent.
        let expecting = try before.flatMap { try expectation?.begin(before: $0.waitSnapshot) }
        let sent = try await send(point)
        result.commandAdvisory = CommandAdvisory.merged([result.commandAdvisory, sent].compactMap { $0 })
        try await pause(timing.postDelay)
        result.settle = await watch?.observe(on: screen, expecting: expecting)
        result.expect = result.settle.flatMap { expecting?.result($0) }
        return result
    }

    private func send(_ point: CoordinatePair) async throws -> CommandAdvisory? {
        try await IOSDeviceInput.send(.tap(DevicePoint(x: point.x, y: point.y), hold: hold), udid: udid)
    }

    private func pause(_ seconds: Double?) async throws {
        if let seconds, seconds > 0 { try await HostWait.pause(for: .seconds(seconds)) }
    }

    // MARK: The element

    private func choose(on screen: Reader.Screen) async throws -> Choice {
        guard case .query = target else { return try await screen.session(chooseOnce) }
        return try await PhysicalScreen.retrying(
            until: .now + .seconds(timing.waitTimeout), pause: .seconds(timing.pollInterval), where: Self.canChange
        ) { try await screen.session(chooseOnce) }
    }

    /// The hit test comes from the same session as the read.
    private func chooseOnce(_ session: Reader.Session) async throws -> Choice {
        func hitTest(_ point: CoordinatePair) async throws -> AccessibilityElement? {
            try await session.element(at: point).map { try JSONDecoder().decode(AccessibilityElement.self, from: $0) }
        }
        var before: PhysicalScreen?
        func read() async throws -> [AccessibilityElement] {
            if let before { return before.roots }
            let screen = try await PhysicalScreen(session.completeSnapshot())
            before = screen
            return screen.roots
        }
        switch target {
        case .query(let query):
            let found = try TouchTarget(roots: await read(), query: query, targeting: targeting, touch: touch)
            let (target, advisory) = try await found.confirmed(hitTest: hitTest)
            return Choice(target: target, advisory: advisory, before: before)
        case .numbered(let entry, let cached):
            if expectation != nil { _ = try await read() }
            let (found, advisory) = try await TouchTarget.numbered(entry, in: cached, touch: touch, hitTest: hitTest, read: read)
            return Choice(target: found, advisory: advisory, before: before)
        case .point:
            throw CLIError(errorDescription: "Unexpected state: a point is not an element.")
        }
    }

    /// Whether `--wait-timeout` goes on after this error.
    static func canChange(_ error: Error) -> Bool {
        if let error = error as? ElementResolutionError { return error.isRetryableDuringWait }
        return PhysicalScreen.isReadFailure(error)
            || ["target_not_at_point", "target_changed", "web_page_incomplete"].contains((error as? CodeProviding)?.code)
    }

    // MARK: Without a touch

    /// Where the positions or the input are not available, a plain tap on an
    /// element gives it the accessibility action instead. That action can do
    /// nothing else. `failure` tells why this Mac cannot send input.
    private func activate(reason: String, failure: Error? = nil) async throws -> Result {
        guard case .query(let query) = target, formThatNeedsTouch == nil else {
            throw failure ?? TargetCapabilityError.physicalIOS(
                verb: "\(verb) \(formThatNeedsTouch ?? "")",
                reason: "it needs a read with positions, which is not available. \(reason).",
                alternative: "Use `sim-use tap` with `#<id>`, --label or --label-contains, or give the point with -x and -y.")
        }
        let selector = try Self.activationSelector(query, hasFrame: !targeting.frameSpecs.isEmpty, reason: reason)
        let result = try await IOSDeviceCommand.Tap.performTap(
            udid: udid, identifier: selector.identifier, label: selector.label, labelContains: selector.labelContains,
            elementType: targeting.elementType)
        var execution = Result(action: result.action, role: result.role, label: result.label, identifier: result.identifier)
        execution.commandAdvisory = CommandAdvisory(
            kind: .activatedWithoutTouch, message: "The element got an accessibility action and not a touch. \(reason)")
        return execution
    }

    /// The part of the command that the accessibility action cannot do.
    private var formThatNeedsTouch: String? {
        if case .numbered = target { return "@N" }
        if hold != nil { return "--duration with an element" }
        if expectation != nil { return "--expect" }
        return timing.waitTimeout > 0 ? "--wait-timeout" : nil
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
}
