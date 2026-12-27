// SPDX-License-Identifier: Apache-2.0
//
//  sim-use-device-input <sim-use version> <command>
//
//  Sends input to a physical iPhone or iPad for sim-use. It is a separate
//  program because it links CoreDevice, which makes each start about 20 ms
//  slower. It is not a public interface: sim-use starts it, from its own
//  directory, with its own version.
//
//    version          Confirm that both programs come from the same build.
//    check            Report if this Mac can send input to a physical device.
//    send <request>   Send the input of one DeviceInputRequest, as JSON.
//
//  Each run writes one DeviceInputReply to stdout, as one line of JSON.

import Darwin
import DeviceInputProtocol
import FBDeviceHID
import Foundation

func finish(_ reply: DeviceInputReply) -> Never {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    // A struct of strings always encodes.
    FileHandle.standardOutput.write(try! encoder.encode(reply) + Data("\n".utf8))
    let exitCode = switch reply.failure?.code {
    case nil: EXIT_SUCCESS
    case .usage: EX_USAGE
    case .versionMismatch: EX_CONFIG
    default: EXIT_FAILURE
    }
    exit(exitCode)
}

func fail(_ code: DeviceInputFailure.Code, _ message: String, coreDevice: String? = nil) -> Never {
    finish(DeviceInputReply(failure: DeviceInputFailure(code, message), coreDevice: coreDevice))
}

let arguments = Array(CommandLine.arguments.dropFirst())
let usage = "Usage: sim-use-device-input <sim-use version> <version|check|send <request>>"
guard arguments.count >= 2 else { fail(.usage, usage) }
// Before anything else: a different version can have a different request format.
guard arguments[0] == DeviceInputProtocol.version else {
    fail(.versionMismatch, "sim-use is \(arguments[0]), but sim-use-device-input is \(DeviceInputProtocol.version).")
}

// CoreDevice is installed once for the Mac, by the newest Xcode that ran its first launch.
func checkHost() -> String? {
    let info = NSDictionary(contentsOfFile: "/Library/Developer/PrivateFrameworks/CoreDevice.framework/Versions/A/Resources/Info.plist")
    let coreDevice = info?["CFBundleVersion"] as? String
    do {
        try DeviceHIDRuntime.check()
    } catch {
        fail(.unsupportedHost, error.localizedDescription, coreDevice: coreDevice)
    }
    return coreDevice
}

switch (arguments[1], arguments.count) {
case ("version", 2):
    finish(DeviceInputReply())
case ("check", 2):
    finish(DeviceInputReply(coreDevice: checkHost()))
case ("send", 3):
    guard let request = try? JSONDecoder().decode(DeviceInputRequest.self, from: Data(arguments[2].utf8)) else {
        fail(.usage, "The request is not a DeviceInputRequest.")
    }
    _ = checkHost()
    do {
        finish(try await InputSender(request: request).send())
    } catch {
        finish(DeviceInputReply(failure: error))
    }
default:
    fail(.usage, usage)
}
