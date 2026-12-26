// SPDX-License-Identifier: Apache-2.0
import Foundation
import FBControlCore
import FBSimulatorControl

// MARK: - Utility Functions
public func getSimulatorSet(
    deviceSetPath: String?,
    logger: ControlCoreLogger
) async throws -> SimulatorSet {
    let configuration = SimulatorControlConfiguration(
        deviceSetPath: deviceSetPath,
        logger: logger
    )

    do {
        let controlSet = try SimulatorControlBootstrap(configuration: configuration)
        return controlSet.set
    } catch {
        logger.info().log("FBSimulatorControl failed to initialize.")
        throw error
    }
} 