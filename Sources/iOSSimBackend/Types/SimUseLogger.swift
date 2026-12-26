// SPDX-License-Identifier: Apache-2.0
import Foundation
import FBControlCore

public final class SimUseLogger: ControlCoreLogger {
    private let base: any ControlCoreLogger

    /// SIM_USE_DEBUG=1 forces stderr and debug-level output on every
    /// logger regardless of what the call site asked for (OR-merged
    /// below), so info-lines like the HID transport-selection signals
    /// become visible in the field (issue #67) — including call sites
    /// that pass their own flags, like `ios batch --verbose`. The
    /// daemon redirects stderr to its logfile but keeps the
    /// environment it was spawned with — combine with a daemon
    /// restart or SIM_USE_NO_DAEMON=1.
    static func debugEnvironmentEnabled(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment["SIM_USE_DEBUG"] == "1"
    }

    public init(debugLogging: Bool = false, writeToStdErr: Bool = true) {
        let debug = Self.debugEnvironmentEnabled()
        base = ControlCoreGlobalConfiguration.systemLogger(
            writingToStderr: writeToStdErr || debug, debugLogging: debugLogging || debug
        )
    }

    public convenience init() { self.init(debugLogging: false, writeToStdErr: false) }

    @discardableResult public func log(_ message: String) -> any ControlCoreLogger { base.log(message) }
    public func info() -> any ControlCoreLogger { base.info() }
    public func debug() -> any ControlCoreLogger { base.debug() }
    public func error() -> any ControlCoreLogger { base.error() }
    public func withName(_ name: String) -> any ControlCoreLogger { base.withName(name) }
    public func withDateFormatEnabled(_ enabled: Bool) -> any ControlCoreLogger { base.withDateFormatEnabled(enabled) }
    public var name: String? { base.name }
    public var level: ControlCoreLogLevel { base.level }
}
