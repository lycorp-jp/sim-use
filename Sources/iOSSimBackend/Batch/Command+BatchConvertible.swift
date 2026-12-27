// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import FBSimulatorControl
import SimUseCore

/// Conformance attached to the iOS-side verb command structs so the
/// `batch` step parser can lift a parsed step into a sequence of
/// `BatchPrimitive`s. iOS-only HID verbs (`key`, `key-combo`,
/// `key-sequence`, `batch`) have no top-level
/// cross-platform wrapper, and the cross-platform verbs (Tap / Type /
/// Paste / Button / Swipe / Touch / Gesture) keep all their
/// batch-relevant state on their `IOSSim<Verb>Command` sub-struct —
/// so attaching here is the single canonical home for both.
@MainActor
public protocol BatchConvertible {
    func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive]
}

private func buildDelayedEvent(
    preDelay: Double?,
    mainEvent: SimulatorHIDEvent,
    postDelay: Double?
) -> SimulatorHIDEvent {
    var events: [SimulatorHIDEvent] = []
    if let preDelay, preDelay > 0 {
        events.append(.delay(preDelay))
    }
    events.append(mainEvent)
    if let postDelay, postDelay > 0 {
        events.append(.delay(postDelay))
    }
    return events.count == 1 ? events[0] : SimulatorHIDEvent.composite(events)
}

extension IOSSimTapCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        // Steps can share one snapshot, so they cannot each read in their own way.
        guard deepRead.mode == nil else {
            // A batch prints the localized description, which `ValidationError` does not have.
            throw CLIError(errorDescription: "--deep-read is not supported in batch steps. Set it on `ios batch`.")
        }
        guard expect.expectation == nil else {
            throw CLIError(errorDescription: "--expect options are not supported in batch steps. Use `sim-use tap` for a step whose result must be confirmed.")
        }
        // Dispatch coordinates: framebuffer space for AX-resolved
        // selectors (issue #34) and for explicit --point/-x/-y through the
        // batch-wide calibration, unless `--coordinate-space native` keeps
        // them raw.
        let resolvedPoint: (x: Double, y: Double)

        if let explicit = try TapCoordinateResolver.resolve(x: targeting.pointX, y: targeting.pointY, point: targeting.point) {
            if targeting.effectiveCoordinateSpace == .ui {
                let calibration = await context.uiSpaceCalibration(
                    fallbackMessage: UISpaceCalibrationLoader.explicitCoordinatesFallback,
                    logger: logger
                )
                resolvedPoint = calibration.hidPoint(x: explicit.x, y: explicit.y)
            } else {
                resolvedPoint = (explicit.x, explicit.y)
            }
        } else {
            let query: AccessibilityQuery
            if let elementID = targeting.elementID {
                query = .id(elementID)
            } else if let elementLabel = targeting.elementLabel {
                query = .label(elementLabel)
            } else if let elementValue = targeting.elementValue {
                query = .value(elementValue)
            } else if let labelContains = targeting.labelContains {
                query = .labelContains(labelContains)
            } else if let labelRegex = targeting.labelRegex {
                query = .labelRegex(pattern: labelRegex)
            } else {
                throw CLIError(errorDescription: "Unexpected state: no coordinates and no element query.")
            }

            func resolve(waitTimeout: TimeInterval, refresh: Bool) async throws -> AccessibilityPoller.ResolvedHIDTarget {
                try await AccessibilityPoller.resolveWithPollingHIDTarget(
                    query: query,
                    simulatorUDID: context.simulatorUDID,
                    waitTimeout: waitTimeout,
                    pollInterval: context.pollInterval,
                    elementType: targeting.elementType,
                    frameFilter: frameFilter,
                    screenProvider: { forceRefresh in
                        let roots = try await context.accessibilityRoots(logger: logger, forceRefresh: refresh || forceRefresh)
                        // Batch-wide lazy calibration; its advisory is
                        // recorded once inside the context.
                        let calibration = await context.orientationCalibration(roots: roots, logger: logger)
                        var screen = AccessibilityPoller.ScreenRead(
                            roots: roots, calibration: calibration, interfaceSize: AccessibilityPoller.turnedSize(of: roots, calibration))
                        screen.webCheck = context.webCheck
                        return screen
                    },
                    touch: .activation,
                    logger: logger
                )
            }
            let readsBefore = context.readCount
            // Whether this step read a screen that can still move after an earlier step.
            var readAfterInput: Bool { context.hasSentInput && context.readCount > readsBefore }
            let hidTarget: AccessibilityPoller.ResolvedHIDTarget
            do {
                let first: AccessibilityPoller.ResolvedHIDTarget?
                var missing: ElementResolutionError?
                do {
                    first = try await resolve(waitTimeout: context.waitTimeout, refresh: false)
                } catch let error as ElementResolutionError {
                    // The snapshot can be from before a step that scrolled, or
                    // the page that a step opened is still on its way in.
                    guard case .offScreen = error, context.hasSentInput, context.waitTimeout == 0 else { throw error }
                    (first, missing) = (nil, error)
                }
                // A target of the cached snapshot is from before that step
                // and is tapped as it is.
                if let first, !readAfterInput {
                    hidTarget = first
                } else {
                    let clock = ContinuousClock()
                    let start = clock.now
                    hidTarget = try await TargetRest.wait(
                        for: first,
                        missing: missing,
                        quiet: context.quiet,
                        limit: context.restLimit,
                        place: \.ui,
                        now: { (clock.now - start) / .seconds(1) },
                        sleep: { try await HostWait.poll(for: .seconds($0)) },
                        read: { try await resolve(waitTimeout: 0, refresh: true) }
                    )
                }
            } catch {
                // With --continue-on-error the next step would tap from this
                // snapshot of a moving screen without waiting.
                if readAfterInput { context.discardSnapshot() }
                throw error
            }
            resolvedPoint = hidTarget.hid
            // Same full-screen-wrapper warning the standalone tap emits;
            // batch has no per-step envelope, so it rides the context to
            // the batch ExecutionResult.
            if let advisory = hidTarget.target.advisory {
                context.recordAdvisory(advisory)
            }
        }

        if let duration, duration > 0 {
            // Match the discrete-execute path: split into down → host
            // sleep → up so UIKit recognisers see a real hold. Pre/post
            // delays bracket the whole sequence as host sleeps.
            var primitives: [BatchPrimitive] = []
            if let preDelay = timing.preDelay, preDelay > 0 {
                primitives.append(.hostSleep(preDelay))
            }
            primitives.append(.hidBarrier(.touch(direction: .down, x: resolvedPoint.x, y: resolvedPoint.y)))
            primitives.append(.hostSleep(duration))
            primitives.append(.hidBarrier(.touch(direction: .up, x: resolvedPoint.x, y: resolvedPoint.y)))
            if let postDelay = timing.postDelay, postDelay > 0 {
                primitives.append(.hostSleep(postDelay))
            }
            return primitives
        }

        // A tap that names no duration holds like the discrete one does. The
        // hold is inside the event, so the step stays one mergeable event.
        let tapEvent: SimulatorHIDEvent
        if case .held(let hold) = IOSSimTapCommand.dispatch(for: duration) {
            tapEvent = .tapAt(x: resolvedPoint.x, y: resolvedPoint.y, duration: hold)
        } else {
            tapEvent = .tapAt(x: resolvedPoint.x, y: resolvedPoint.y)
        }
        return [.hidMergeable(buildDelayedEvent(preDelay: timing.preDelay, mainEvent: tapEvent, postDelay: timing.postDelay))]
    }
}

extension IOSSimSwipeCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        let userCoords = try resolvedCoordinates()
        let swipeDuration = duration ?? 1.0
        let swipeDelta = delta ?? 50.0

        let coords: (startX: Double, startY: Double, endX: Double, endY: Double)
        if coordinateSpace == .ui {
            let calibration = await context.uiSpaceCalibration(
                fallbackMessage: UISpaceCalibrationLoader.explicitCoordinatesFallback,
                logger: logger
            )
            let start = calibration.hidPoint(x: userCoords.startX, y: userCoords.startY)
            let end = calibration.hidPoint(x: userCoords.endX, y: userCoords.endY)
            coords = (start.x, start.y, end.x, end.y)
        } else {
            coords = (userCoords.startX, userCoords.startY, userCoords.endX, userCoords.endY)
        }

        let swipeEvent = SimulatorHIDEvent.swipe(
            coords.startX,
            yStart: coords.startY,
            xEnd: coords.endX,
            yEnd: coords.endY,
            delta: swipeDelta,
            duration: swipeDuration
        )
        return [.hidMergeable(buildDelayedEvent(preDelay: preDelay, mainEvent: swipeEvent, postDelay: postDelay))]
    }
}

extension IOSSimGestureCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        if preset.isMultiTouch {
            // The same two-finger trajectory as the standalone verb, on the
            // batch-wide calibration unless `--coordinate-space native`.
            let calibration: OrientationCalibration? = effectiveCoordinateSpace == .ui
                ? await context.uiSpaceCalibration(
                    fallbackMessage: "Screen orientation could not be determined; '\(preset.rawValue)' was laid out in device-native portrait axes and may land in the wrong place if the device is rotated.",
                    logger: logger
                )
                : nil
            let event = try multiTouchEvent(calibration: calibration, logger: logger)
            return [.hidBarrier(buildDelayedEvent(preDelay: preDelay, mainEvent: event, postDelay: postDelay))]
        }

        // Directional presets ride the batch-wide calibration (issue #66) —
        // computed lazily once per run and shared with tap selector steps.
        // An unreachable AX tree degrades to an identity dispatch with a
        // recorded advisory instead of failing the whole batch.
        let gestureDuration = duration ?? preset.defaultDuration
        let gestureDelta = delta ?? preset.defaultDelta
        let calibration = await context.uiSpaceCalibration(
            fallbackMessage: "Screen orientation could not be determined; '\(preset.rawValue)' was dispatched in device-native portrait axes and may point the wrong way if the device is rotated.",
            logger: logger
        )
        let visual = GestureOrientationMapping.visualSize(
            explicitWidth: screenWidth, explicitHeight: screenHeight, calibration: calibration)
        let stroke = preset.strokes(screenWidth: visual.width, screenHeight: visual.height)[0]
        let coords = GestureOrientationMapping.hidStroke(stroke, calibration: calibration)

        let gestureEvent = SimulatorHIDEvent.swipe(
            coords.startX,
            yStart: coords.startY,
            xEnd: coords.endX,
            yEnd: coords.endY,
            delta: gestureDelta,
            duration: gestureDuration
        )

        return [.hidMergeable(buildDelayedEvent(preDelay: preDelay, mainEvent: gestureEvent, postDelay: postDelay))]
    }
}

extension IOSSimTouchCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        // One batch-wide calibration covers both halves of the touch.
        let point: (x: Double, y: Double)
        if coordinateSpace == .ui {
            let calibration = await context.uiSpaceCalibration(
                fallbackMessage: UISpaceCalibrationLoader.explicitCoordinatesFallback,
                logger: logger
            )
            point = calibration.hidPoint(x: pointX, y: pointY)
        } else {
            point = (pointX, pointY)
        }
        let touchDownEvent = SimulatorHIDEvent.touch(direction: .down, x: point.x, y: point.y)
        let touchUpEvent = SimulatorHIDEvent.touch(direction: .up, x: point.x, y: point.y)

        if touchDown && touchUp {
            let holdDelay = delay ?? 0.1
            return [
                .hidBarrier(touchDownEvent),
                .hostSleep(holdDelay),
                .hidBarrier(touchUpEvent)
            ]
        }

        if touchDown {
            return [.hidMergeable(touchDownEvent)]
        }

        return [.hidMergeable(touchUpEvent)]
    }
}

extension IOSSimButtonCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        // Batches run against a single iOS simulator session, so an
        // Android-only button (back / recents) inside a batch is a
        // user error. Surface it instead of falling through to a
        // nil-force-unwrap crash on `iosHidButton`.
        guard let hidButton = buttonType.iosHidButton else {
            throw CLIError(errorDescription:
                "`button \(buttonType.rawValue)` is not supported inside an iOS batch. Supported on iOS: \(ButtonType.supportedOnIOSList)."
            )
        }
        if let duration {
            let composite = SimulatorHIDEvent.composite([
                .button(direction: .down, button: hidButton),
                .delay(duration),
                .button(direction: .up, button: hidButton)
            ])
            return [.hidMergeable(composite)]
        }

        return [.hidMergeable(.shortButtonPress(hidButton))]
    }
}

extension IOSSimKeyCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        if let duration {
            let composite = SimulatorHIDEvent.composite([
                .keyboard(direction: .down, keyCode: UInt32(keycode)),
                .delay(duration),
                .keyboard(direction: .up, keyCode: UInt32(keycode))
            ])
            return [.hidMergeable(composite)]
        }

        return [.hidMergeable(.shortKeyPress(UInt32(keycode)))]
    }
}

extension IOSSimKeySequenceCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        let parsedKeycodes = try parseCommaSeparatedIntsStrict(keycodesString, fieldName: "keycodes")
        let keyDelay = delay ?? 0.1
        var events: [SimulatorHIDEvent] = []

        for (index, keycode) in parsedKeycodes.enumerated() {
            events.append(.shortKeyPress(UInt32(keycode)))
            if index < parsedKeycodes.count - 1 && keyDelay > 0 {
                events.append(.delay(keyDelay))
            }
        }

        return [.hidMergeable(SimulatorHIDEvent.composite(events))]
    }
}

extension IOSSimKeyComboCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        let parsedModifiers = try parseCommaSeparatedIntsStrict(modifiersString, fieldName: "modifier keycodes")

        var events: [SimulatorHIDEvent] = []
        for modifier in parsedModifiers {
            events.append(.keyboard(direction: .down, keyCode: UInt32(modifier)))
        }
        events.append(.shortKeyPress(UInt32(key)))
        for modifier in parsedModifiers.reversed() {
            events.append(.keyboard(direction: .up, keyCode: UInt32(modifier)))
        }

        return [.connectHardwareKeyboard, .hidMergeable(SimulatorHIDEvent.composite(events))]
    }
}

extension IOSSimPasteCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        // `--stdin` is meaningless inside a batch because each step is
        // already one parsed line; reject early so the daemon-side
        // bypass logic on `Batch` doesn't have to special-case it.
        guard !useStdin else {
            throw ValidationError("`paste --stdin` is not supported as a batch step. Pass the text inline (`paste 'hello'`) or via `--file`.")
        }

        let inputText: String
        if let text {
            inputText = text
        } else if let inputFile {
            do {
                inputText = try String(contentsOfFile: inputFile, encoding: .utf8)
            } catch {
                throw ValidationError("Failed to read paste input file '\(inputFile)': \(error.localizedDescription)")
            }
        } else {
            throw ValidationError("`paste` step requires inline text or `--file <path>`.")
        }

        guard !inputText.isEmpty else {
            throw ValidationError("`paste` step text is empty; nothing to paste.")
        }

        var template = self
        template.text = inputText
        template.inputFile = nil
        template.device.resolved = context.simulatorUDID
        let action = BatchHostAction(label: "paste (\(inputText.utf8.count) bytes)") { session, _ in
            _ = try await template.execute(in: session)
        }
        return [.hostAction(action)]
    }
}

extension IOSSimTypeCommand: BatchConvertible {
    public func toBatchPrimitives(context: BatchContext, logger: SimUseLogger) async throws -> [BatchPrimitive] {
        let inputText: String
        switch (text, useStdin, inputFile) {
        case (let positionalText?, false, nil):
            inputText = positionalText
        case (nil, true, nil):
            inputText = try StandardInputText.read()
        case (nil, false, let file?):
            inputText = try IOSSimTypeCommand.readFromFile(file)
        default:
            throw CLIError(errorDescription: "Invalid input configuration.")
        }

        let hidEvents = try TextToHIDEvents.convertTextToHIDEvents(inputText)
        guard !hidEvents.isEmpty else {
            return []
        }

        switch context.typeSubmissionMode {
        case .composite:
            return [.connectHardwareKeyboard, .hidMergeable(SimulatorHIDEvent.composite(hidEvents))]
        case .chunked:
            let chunkSize = max(1, context.typeChunkSize)
            var primitives: [BatchPrimitive] = [.connectHardwareKeyboard]
            var start = 0
            while start < hidEvents.count {
                let end = min(start + chunkSize, hidEvents.count)
                let chunkEvents = Array(hidEvents[start..<end])
                primitives.append(.hidBarrier(SimulatorHIDEvent.composite(chunkEvents)))
                start = end
            }
            return primitives
        }
    }
}
