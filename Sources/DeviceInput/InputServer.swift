// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import DeviceInputProtocol
import Foundation
import SimUseCore

/// Sends many inputs from one process. The input service of the device gets
/// slower with each process that connects to it, not with each input.
///
/// It is a `DaemonServer`, thus `sim-use daemon stop` and `daemon status` also
/// find it, and it ends after 10 minutes without a request.
@MainActor
enum InputServer {
    fileprivate static var resident = ResidentInput()

    static func run(udid: String, identity: String) async throws {
        DaemonDispatch.commandParser = { try SendInput.parse(Array($0.dropFirst())) }
        try await DaemonServer(udid: udid, connectionIdentity: identity).run()
    }

    /// The server gives it one request at a time.
    fileprivate static func send(_ json: String) async -> DeviceInputReply {
        let pid = getpid()
        do throws(DeviceInputFailure) {
            guard let request = try? JSONDecoder().decode(DeviceInputRequest.self, from: Data(json.utf8)) else {
                throw DeviceInputFailure(.usage, "The request is not a DeviceInputRequest.")
            }
            try checkHost()
            var (reply, connection) = try await InputSender(request: request, resident: resident).send()
            guard let servicePID = reply.inputServicePID else { throw .outcomeUnknown("The input service of the device is not known.") }
            reply.resident = resident.succeeded(connection: connection, servicePID: servicePID, pid: pid)
            return reply
        } catch {
            var reply = DeviceInputReply(failure: error)
            reply.resident = resident.failed(error, pid: pid)
            return reply
        }
    }
}

/// The one command of the server. A failure is part of the reply, so the
/// server never has to classify it.
private struct SendInput: SimUseExecutableCommand {
    @Argument var request: String
    var jsonOutput: Bool { true }

    func execute() async throws -> DeviceInputReply { await InputServer.send(request) }
    func format(_ result: DeviceInputReply) -> CommandOutput { .line("") }
}
