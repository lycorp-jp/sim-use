// SPDX-License-Identifier: Apache-2.0
import Foundation

/// The parts of `launch`, `terminate` and `install` that both platforms share.
public enum AppControl {
    /// Longest time that one `simctl` or `adb` install can take.
    public static let installTimeout: TimeInterval = 300

    // MARK: - Results

    public struct LaunchResult: Codable, Sendable {
        public enum Start: String, Codable, Sendable {
            case launched
            case restarted
            /// The app was already running and is in front now.
            case broughtToFront = "brought_to_front"
        }

        public let appId: String
        public let pid: Int?
        public let start: Start
        /// What the screen did after the launch. Nil with `--no-wait`.
        public var settle: ActionObservation?
        /// The app that is in front instead of the launched one.
        public var otherAppInFront: String?

        public init(appId: String, pid: Int?, start: Start, settle: ActionObservation? = nil, otherAppInFront: String? = nil) {
            self.appId = appId
            self.pid = pid
            self.start = start
            self.settle = settle
            self.otherAppInFront = otherAppInFront
        }

        public var output: CommandOutput {
            let process = pid.map { " (pid \($0))" } ?? ""
            if let otherAppInFront {
                return .line("""
                    The launch of \(appId)\(process) was sent once, but \(otherAppInFront) is in front. \
                    The app can still be starting, or an alert or another app can cover it. \
                    Do not launch it again: answer what covers it, or run `sim-use ui` for the next screen.
                    \(settle?.screenText ?? "")
                    """)
            }
            let line = switch start {
            case .launched: "✓ Launched \(appId)\(process)"
            case .restarted: "✓ Restarted \(appId)\(process)"
            case .broughtToFront: "✓ \(appId)\(process) was already running and is in front now"
            }
            return CommandOutput.line(line).adding(settle)
        }
    }

    public struct TerminateResult: Codable, Sendable {
        public let appId: String
        public let wasRunning: Bool

        public init(appId: String, wasRunning: Bool) {
            self.appId = appId
            self.wasRunning = wasRunning
        }

        public var output: CommandOutput {
            .line(wasRunning ? "✓ Terminated \(appId)" : "✓ \(appId) was not running")
        }
    }

    public struct InstallResult: Codable, Sendable {
        /// Nil when the device does not show which app the file contains.
        public let appId: String?
        public let version: String?
        /// The app was running, and the installation stopped it.
        public let stoppedRunningApp: Bool

        public init(appId: String?, version: String? = nil, stoppedRunningApp: Bool) {
            self.appId = appId
            self.version = version
            self.stoppedRunningApp = stoppedRunningApp
        }

        public var output: CommandOutput {
            guard let appId else { return .line("✓ Installed") }
            var lines = ["✓ Installed \(appId)" + (version.map { " \($0)" } ?? "")]
            if stoppedRunningApp { lines.append("The app was running and the installation stopped it.") }
            lines.append("Not launched: run `sim-use launch \(appId)`.")
            return .line(lines.joined(separator: "\n"))
        }
    }

    // MARK: - Arguments

    /// An id goes to a shell on the device, so nothing else may pass.
    public static func validate(appId: String) throws {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard !appId.isEmpty, !appId.hasPrefix("-"), appId.unicodeScalars.allSatisfy(allowed.contains) else {
            throw AppControlError.invalidId(appId)
        }
    }

    public static func absolutePath(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
    }

    /// The daemon has its own working directory, so it gets the absolute path.
    public static func daemonArguments(from arguments: [String], path: String) -> [String] {
        var arguments = arguments
        // The last one: the file can have the name of the command.
        if let index = arguments.lastIndex(of: path) { arguments[index] = absolutePath(path) }
        return arguments
    }

    /// The file to install, or an error that names the correct type.
    public static func installFile(_ path: String, type: String, otherType: String, otherPlatform: String, platform: String) throws -> String {
        let absolute = absolutePath(path)
        guard FileManager.default.fileExists(atPath: absolute) else {
            throw AppControlError.installFailed(path: path, reason: "No such file.", hint: nil)
        }
        let found = (absolute as NSString).pathExtension.lowercased()
        guard found == type else {
            throw AppControlError.installFailed(
                path: path, reason: "\(platform) needs a .\(type) file.",
                hint: found == otherType ? "A .\(otherType) file is for \(otherPlatform). Select the target with --device." : nil)
        }
        return absolute
    }

    // MARK: - Similar ids

    /// Installed ids that the caller could have meant.
    static func similar(to appId: String, in installed: some Sequence<String>) -> [String] {
        let wanted = appId.lowercased()
        let name = wanted.split(separator: ".").last.map(String.init) ?? wanted
        return installed
            .map { (id: $0, distance: distance(wanted, $0.lowercased())) }
            .filter { $0.distance <= 3 || (name.count >= 4 && $0.id.lowercased().contains(name)) }
            .sorted { ($0.distance, $0.id) < ($1.distance, $1.id) }
            .prefix(3)
            .map(\.id)
    }

    public static func notInstalled(_ appId: String, installed: some Sequence<String>) -> AppControlError {
        .notInstalled(appId, similar: similar(to: appId, in: installed))
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let b = Array(b)
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, diagonal + (x == y ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }
}

public enum AppControlError: LocalizedError, HintProviding, Equatable {
    case invalidId(String)
    case notInstalled(String, similar: [String])
    case launchFailed(String, reason: String)
    /// The launch was sent, and the device did not confirm it in time.
    case launchUnconfirmed(String)
    /// The process of the launch is gone, or another one took its place.
    case exitedAfterLaunch(String)
    /// The app runs already, and arguments reach only a new process.
    case argumentsNeedRestart(String)
    case argumentsUnsupported
    case terminateFailed(String, reason: String)
    case installFailed(path: String, reason: String, hint: String?)

    public var errorDescription: String? {
        switch self {
        case .invalidId(let id): "'\(id)' is not a bundle id or package name."
        case .notInstalled(let id, _): "\(id) is not installed."
        case .launchFailed(let id, let reason): "Could not launch \(id). \(reason)"
        case .launchUnconfirmed(let id): "The launch of \(id) was sent once, but its result is unknown: the device did not confirm it in time."
        case .exitedAfterLaunch(let id): "\(id) was launched, but its process exited while sim-use waited for the screen."
        case .argumentsNeedRestart(let id): "\(id) is already running, so the launch arguments would not reach it. Nothing was sent."
        case .argumentsUnsupported: "Launch arguments are not supported on Android. Nothing was sent."
        case .terminateFailed(let id, let reason): "Could not terminate \(id). \(reason)"
        case .installFailed(let path, let reason, _): "Could not install \(path). \(reason)"
        }
    }

    public var hint: String? {
        switch self {
        case .invalidId: "Use the id, for example com.example.app, and not the name on the home screen."
        case .notInstalled(_, let similar):
            (similar.isEmpty ? "" : "Similar installed apps: \(similar.joined(separator: ", ")). ")
                + "To install an app, run `sim-use install <path>`."
        case .launchFailed, .terminateFailed: nil
        case .launchUnconfirmed: "Run `sim-use ui` to see the screen before you launch the app again."
        case .exitedAfterLaunch: "This is probably a crash at the start. Read the crash log. sim-use did not launch the app again."
        case .argumentsNeedRestart: "Add --restart to stop the app and launch it with the arguments."
        case .argumentsUnsupported: "To send intent extras, use `adb shell am start`."
        case .installFailed(_, _, let hint): hint
        }
    }
}

/// Help texts of the three commands, the same on each platform.
public enum AppControlHelp {
    public static let launch = "Launch an app and show its first screen."
    public static let launchDiscussion = """
    Waits until the screen stops changing and prints it with @N numbers, so
    no separate `ui` is necessary. An app that is already running comes to
    the front with its state; use --restart for a new process.

    Examples:
      sim-use launch com.example.app
      sim-use launch com.example.app --restart
      sim-use launch com.example.app -- -SkipOnboarding YES   # iOS only
    """
    public static let terminate = "Terminate a running app."
    public static let terminateDiscussion = "The next command does not report this as a crash. An app that is not running is not an error."
    public static let install = "Install an app from a local file: .app on iOS, .apk on Android."
    public static let installDiscussion = "On an iPhone or iPad, use a device build signed for that device. Replaces an installed version and keeps its data. Stops the app if it is running, and does not launch it."
    public static let appId = "Bundle id (iOS) or package name (Android)."
    public static let restart = "Stop the app first if it is running."
    public static let arguments = "Arguments for the app, after `--`. iOS only."
    public static let path = "The .app (iOS) or .apk (Android) to install."
}
