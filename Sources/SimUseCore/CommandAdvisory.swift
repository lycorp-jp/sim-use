// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Per-command informational advisory carried in the success envelope under
/// `advisory`. Unlike `ProcessAdvisory` (`process`), this describes the
/// command result itself and is rendered client-side so daemon stderr never
/// swallows it.
public struct CommandAdvisory: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case fullScreenTapTarget = "full_screen_tap_target"
        case orientationCalibrationFallback = "orientation_calibration_fallback"
        case remoteContentRecovery = "remote_content_recovery"
        /// Another process draws a part of the screen, and the place of its
        /// elements could not be found.
        case remoteFramesUnknown = "remote_frames_unknown"
        /// The web page shows more elements than one read checks.
        case webElementLimit = "web_element_limit"
        case webPositionsUncorrected = "web_positions_uncorrected"
        /// Some elements are outside the visible part of a panel, or behind
        /// another element, and are not listed.
        case cutOffElements = "cut_off_elements"
        /// The tap by `@N` went to a control inside the target.
        case innerControlTapped = "inner_control_tapped"
        /// The touch on a button went to a point where the device names only
        /// the search bar around it.
        case outerControlAtPoint = "outer_control_at_point"
        /// An Xcode 27 resizable app session (Resize Mode) is active on
        /// the simulator: the frontmost app renders on a virtual
        /// "Resizable" display while every simulator primitive sim-use
        /// drives is bound to the main display (issue #143).
        case resizableAppSession = "resizable_app_session"
        /// CoreDevice did not report the rotation of the display, which the
        /// screenshot of the main display or a tap on the inner display needs.
        case screenshotOrientationUnknown = "screenshot_orientation_unknown"
        /// The app does not fill the display: `ui` starts at the corner of
        /// the app, the screenshot at the corner of the display.
        case screenshotAppInset = "screenshot_app_inset"
        /// The app and the screenshot have opposite orientations: the
        /// interface turned during the capture.
        case screenshotTurned = "screenshot_turned"
        /// The app could not be read, so nothing confirms the coordinates.
        case screenshotAppUnknown = "screenshot_app_unknown"
        /// Input went to a physical device with a version of iOS on which
        /// its place was not measured.
        case unverifiedOSVersion = "unverified_os_version"
        /// The input service of a physical device took so many inputs that
        /// it will lose some, and needs a restart.
        case inputServiceWorn = "input_service_worn"
        /// `ui` read a physical device without the positions of the elements.
        case devicePositionsUnavailable = "device_positions_unavailable"
        /// `tap` on a physical device used an accessibility action, because
        /// a touch was not possible.
        case activatedWithoutTouch = "activated_without_touch"
        /// `ui` could not check all elements of a web page on a physical device.
        case webPageIncomplete = "web_page_incomplete"
    }

    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }

    /// Collapse several advisories into the single `advisory` slot the
    /// success envelope carries. Multi-step surfaces (batch) join their
    /// per-step messages line by line under the first advisory's kind;
    /// the renderer prefixes each line so the text output stays scannable.
    public static func merged(_ advisories: [CommandAdvisory]) -> CommandAdvisory? {
        guard let first = advisories.first else { return nil }
        guard advisories.count > 1 else { return first }
        return CommandAdvisory(
            kind: first.kind,
            message: advisories.map(\.message).joined(separator: "\n")
        )
    }
}

/// Adopted by `ExecutionResult` types that can carry a per-command
/// advisory. Both envelope layers hoist `commandAdvisory` to the
/// top-level `advisory` key: `executeAsDaemonResponse` on the daemon
/// side and `resolveExecutionResult` on the in-process side.
///
/// Contract: the advisory must NOT appear in the conformer's own
/// encoded output — the envelope carries it, so a synthesized Codable
/// that includes the stored property would silently duplicate it
/// inside `data`. Exclude it with a `CodingKeys` enum that omits the
/// property (give the property a default value so decode synthesis
/// keeps working), and register the conformer in
/// `CommandAdvisoryContractTests`, which pins exactly this.
public protocol CommandAdvisoryProviding {
    var commandAdvisory: CommandAdvisory? { get }
}

public enum CommandAdvisoryRenderer {
    public static func banner(for advisory: CommandAdvisory) -> String {
        advisory.message
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { "[i] \($0)" }
            .joined(separator: "\n")
    }
}
