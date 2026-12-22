// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation

/// The flag every action shares for what happens after it was sent.
public struct SettleOptions: ParsableArguments {
    @Flag(
        name: .customLong("no-wait"),
        help: "Return as soon as the action was sent. By default the command waits until the screen stops changing (up to 3 seconds) and prints what differs from your last `ui`."
    )
    public var noWait: Bool = false

    public init() {}
}
