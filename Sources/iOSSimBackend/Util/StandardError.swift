// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

// Stream that writes TextOutputStream data to stderr without extending FileHandle
struct StandardErrorStream: TextOutputStream {
    func write(_ string: String) {
        OutputStreamWriter.write(string, to: .standardError)
    }
}

var standardError = StandardErrorStream()