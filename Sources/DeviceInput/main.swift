// SPDX-License-Identifier: Apache-2.0
//
//  sim-use-device-input <sim-use version> <command>
//
//  Sends input to a physical iPhone or iPad for sim-use. It is a separate
//  program because it links CoreDevice, which makes each start about 20 ms
//  slower. It is not a public interface: sim-use starts it, from its own
//  directory, with its own version.
//
//    version   Confirm that both programs come from the same build.
//    check     Report if this Mac can send input to a physical device.
//
//  Each run writes one JSON object to stdout.

import Darwin
import DeviceInputProtocol
import FBDeviceHID
import Foundation

struct Reply: Encodable {
    var ok = true
    var version = DeviceInputProtocol.version
    var code: String?
    var message: String?
    var coreDevice: String?
}

func finish(_ reply: Reply, exitCode: Int32) -> Never {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    // A struct of strings always encodes.
    FileHandle.standardOutput.write(try! encoder.encode(reply) + Data("\n".utf8))
    exit(exitCode)
}

func fail(_ code: String, _ message: String, coreDevice: String? = nil, exitCode: Int32) -> Never {
    finish(Reply(ok: false, code: code, message: message, coreDevice: coreDevice), exitCode: exitCode)
}

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 2, let caller = arguments.first, let command = arguments.last else {
    fail("usage", "Usage: sim-use-device-input <sim-use version> <version|check>", exitCode: EX_USAGE)
}
// Before anything else: a different version can have a different request format.
guard caller == DeviceInputProtocol.version else {
    fail("version_mismatch", "sim-use is \(caller), but sim-use-device-input is \(DeviceInputProtocol.version).", exitCode: EX_CONFIG)
}

switch command {
case "version":
    finish(Reply(), exitCode: EXIT_SUCCESS)
case "check":
    // CoreDevice is installed once for the Mac, by the newest Xcode that ran its first launch.
    let info = NSDictionary(contentsOfFile: "/Library/Developer/PrivateFrameworks/CoreDevice.framework/Versions/A/Resources/Info.plist")
    let coreDevice = info?["CFBundleVersion"] as? String
    do {
        try DeviceHIDRuntime.check()
        finish(Reply(coreDevice: coreDevice), exitCode: EXIT_SUCCESS)
    } catch {
        fail("unsupported_host", error.localizedDescription, coreDevice: coreDevice, exitCode: EXIT_FAILURE)
    }
default:
    fail("usage", "Unknown command: \(command)", exitCode: EX_USAGE)
}
