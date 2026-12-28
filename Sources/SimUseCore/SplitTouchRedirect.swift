// SPDX-License-Identifier: Apache-2.0
import Foundation

/// The refusal of `touch` with only `--down` or only `--up`, on a target
/// whose input channel cannot keep a finger down between two commands.
public enum SplitTouchRedirect {
    public static func message(target: String, x: Double, y: Double, udid: String) -> String {
        // Not `Int`, which traps on a value that is too large for it.
        let xi = String(format: "%.0f", x.rounded())
        let yi = String(format: "%.0f", y.rounded())
        return "Split touch form (--down or --up alone) is not supported on \(target). "
            + "Use the atomic form `sim-use touch --x \(xi) --y \(yi) "
            + "--down --up --delay <seconds> --udid \(udid)` instead, "
            + "or `sim-use tap` for a simple tap."
    }
}
