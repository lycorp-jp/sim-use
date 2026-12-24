// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation

/// The flag of the commands that find elements on an iOS simulator.
public struct DeepReadOptions: ParsableArguments {
    @Option(
        name: .customLong("deep-read"),
        help: ArgumentHelp(
            "iOS simulator only. Also read the deeper tree that apps give to test clients. It has elements that the normal read misses, such as map markers and parts of a date picker, and takes some hundred milliseconds more. auto: only when the screen shows a sign of such elements. on: always. off: never. Default: auto for `ui`, and the value of your last `ui` for the other commands. An action uses the value of your last `ui` when it compares the screen.",
            valueName: "auto|on|off"
        )
    )
    public var mode: DeepReadMode?

    public init() {}

    /// For a command that works with what the caller saw in the last `ui`.
    public func mode(afterLastReadOf udid: String, home: URL = OutlineCache.homeDirectory) -> DeepReadMode {
        mode ?? .ofLastRead(udid: udid, home: home)
    }
}

extension DeepReadMode {
    /// The mode of the last `ui`. A command without the option uses this one.
    public static func ofLastRead(udid: String, home: URL = OutlineCache.homeDirectory) -> DeepReadMode {
        (try? OutlineCache.read(udid: udid, home: home))?.deepRead ?? .auto
    }
}
