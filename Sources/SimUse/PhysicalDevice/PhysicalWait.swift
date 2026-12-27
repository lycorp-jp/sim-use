// SPDX-License-Identifier: Apache-2.0
import Foundation
import iOSDeviceBackend
import SimUseCore

/// `wait` on a physical device.
enum PhysicalWait {
    static func run(_ request: WaitRequest, udid: String) async throws -> WaitResult {
        do {
            return try await DeviceScreenReader.withScreen(of: udid) { try await run(request, on: $0) }
        } catch let unavailable as DeviceScreenReader.Unavailable {
            guard unavailable.isFault else {
                throw TargetCapabilityError.physicalIOS(
                    verb: "wait", reason: "it needs a read with positions, which is not available. \(unavailable.reason).",
                    alternative: "Run `sim-use ui` again until the outline shows the state you expect.")
            }
            throw CLIError(errorDescription: "\(unavailable.reason). Run the command again.")
        }
    }

    /// The alias cache is not written: `wait` must not change the caller's `@N`.
    static func run(_ request: WaitRequest, on screen: DeviceScreenReader.Screen) async throws -> WaitResult {
        let start = ContinuousClock.now
        let end = start + .seconds(request.timeout)
        var result = try await WaitEngine.run(
            request,
            now: { (ContinuousClock.now - start) / .seconds(1) },
            sleep: { try await HostWait.poll(for: .seconds($0)) },
            fetch: {
                try await PhysicalScreen.retrying(until: end) {
                    try await screen.session { session in
                        guard request.selector == nil else { return try await PhysicalScreen(session.snapshot()).waitSnapshot }
                        let movement = try await session.movement()
                        return WaitSnapshot(appLabel: movement.appLabel, digest: movement.digest, elementCount: movement.count, isFinal: true)
                    }
                }
            }
        )
        result.platform = "ios"
        return result
    }
}
