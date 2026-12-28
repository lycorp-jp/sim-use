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
//    send -           Read one DeviceInputRequest as JSON from stdin.
//    serve <udid> <identity>
//                     Stay, and send the inputs that sim-use gives over the
//                     socket of a DaemonServer. See InputServer.swift.
//
//  Each run writes one DeviceInputReply to stdout, as one line of JSON.
//  Only `serve` does not: its replies go over the socket.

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

func fail(_ code: DeviceInputFailure.Code, _ message: String) -> Never {
    finish(DeviceInputReply(failure: DeviceInputFailure(code, message)))
}

let arguments = Array(CommandLine.arguments.dropFirst())
let usage = "Usage: sim-use-device-input <sim-use version> <version|check|send -|serve <udid> <identity>>"
guard arguments.count >= 2 else { fail(.usage, usage) }
// Before anything else: a different version can have a different request format.
guard arguments[0] == DeviceInputProtocol.version else {
    fail(.versionMismatch, "sim-use is \(arguments[0]), but sim-use-device-input is \(DeviceInputProtocol.version).")
}

// CoreDevice is installed once for the Mac, by the newest Xcode that ran its first launch.
func checkHost() throws(DeviceInputFailure) {
    do {
        try DeviceHIDRuntime.check()
    } catch {
        throw DeviceInputFailure(.unsupportedHost, error.localizedDescription)
    }
}

func coreDeviceVersion() -> String? {
    let info = NSDictionary(contentsOfFile: "/Library/Developer/PrivateFrameworks/CoreDevice.framework/Versions/A/Resources/Info.plist")
    return info?["CFBundleVersion"] as? String
}

switch (arguments[1], arguments.count) {
case ("version", 2):
    finish(DeviceInputReply())
case ("check", 2):
    do {
        try checkHost()
        finish(DeviceInputReply(coreDevice: coreDeviceVersion()))
    } catch {
        finish(DeviceInputReply(failure: error, coreDevice: coreDeviceVersion()))
    }
case ("send", 3):
    guard arguments[2] == "-", let input = try? FileHandle.standardInput.readToEnd(),
          let request = try? JSONDecoder().decode(DeviceInputRequest.self, from: input) else {
        fail(.usage, "The request is not a DeviceInputRequest.")
    }
    do {
        try checkHost()
        finish(try await InputSender(request: request).send().reply)
    } catch {
        finish(DeviceInputReply(failure: error, coreDevice: error.code == .unsupportedHost ? coreDeviceVersion() : nil))
    }
case ("serve", 4):
    do {
        try await InputServer.run(udid: arguments[2], identity: arguments[3])
    } catch {
        fail(.usage, "\(error)")
    }
default:
    fail(.usage, usage)
}
