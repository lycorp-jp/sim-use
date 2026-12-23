// SPDX-License-Identifier: Apache-2.0
import Foundation
import FBSimulatorControl

@MainActor
public enum BatchPrimitive {
    case hidMergeable(FBSimulatorHIDEvent)
    case hidBarrier(FBSimulatorHIDEvent)
    case hostSleep(TimeInterval)
    /// Arbitrary host-side work (e.g. `simctl pbcopy` for `paste` steps).
    /// Forces a flush of pending mergeable HID events first so visible
    /// ordering matches the step list. Receives the live HID `Session`
    /// and logger so the action can perform follow-up HID work without
    /// re-creating a connection.
    case hostAction(BatchHostAction)
}

/// Holder for `BatchPrimitive.hostAction`'s closure. Wrapping in a
/// nominal type keeps the enum discoverable in switches and avoids
/// having to spell out the closure signature at every use site.
@MainActor
public struct BatchHostAction {
    public let label: String
    public let perform: (HIDInteractor.Session, SimUseLogger) async throws -> Void

    public init(label: String, perform: @escaping (HIDInteractor.Session, SimUseLogger) async throws -> Void) {
        self.label = label
        self.perform = perform
    }
}

extension BatchPrimitive {
    static let hardwareKeyboardLabel = "connect hardware keyboard if the software keyboard is shown"

    /// First primitive of a `type` or `key-combo` step: those send
    /// modified keys, which need the hardware keyboard (see the callee).
    /// Plain `key` and `key-sequence` steps do not get it, as the
    /// standalone commands do not: hiding the software keyboard there
    /// would move what a later coordinate tap hits.
    static var connectHardwareKeyboard: BatchPrimitive {
        .hostAction(BatchHostAction(label: hardwareKeyboardLabel) { session, logger in
            try await HIDInteractor.connectHardwareKeyboardIfSoftwareKeyboardShown(in: session, logger: logger)
        })
    }
}

public struct BatchPlan {
    public let primitives: [BatchPrimitive]

    public init(primitives: [BatchPrimitive]) {
        self.primitives = primitives
    }
}