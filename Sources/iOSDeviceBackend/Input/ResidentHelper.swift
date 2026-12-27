// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import SimUseCore

/// The process of `sim-use-device-input` that stays for one device. It is
/// started with the first input, and replaced when it cannot send any more.
struct ResidentHelper {
    private let udid: String
    private let paths: DaemonPaths
    private let server: DaemonExecutable
    private let startTimeout: Duration

    init(udid: String, helper: URL, directory: URL, startTimeout: Duration) {
        self.udid = udid
        self.startTimeout = startTimeout
        paths = DaemonPaths(udid: udid, baseDirectory: directory)
        // A new build can have the version of the build before it.
        let file = try? FileManager.default.attributesOfItem(atPath: helper.path)
        let changed = (file?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let identity = "\(helper.path) \(file?[.systemFileNumber] ?? 0) \(changed)"
        server = DaemonExecutable(
            url: helper, arguments: [DeviceInputProtocol.version, "serve", udid, identity], connectionIdentity: identity)
    }

    /// Returns nil when nothing was sent because the process could not be used.
    func send(_ request: String, timeout: Duration) async throws -> DeviceInputReply? {
        guard let reply = try await sendOnce(request, timeout: timeout) else { return nil }
        guard reply.failure?.code == .helperOutdated else { return reply }
        // That process sent nothing, and it is stopped now.
        return try await sendOnce(request, timeout: timeout)
    }

    private func sendOnce(_ request: String, timeout: Duration) async throws -> DeviceInputReply? {
        let reply: DeviceInputReply
        do {
            let data = try await DaemonClient.invoke(
                command: "send", args: [request], udid: udid, baseDirectory: paths.baseDirectory, server: server,
                startTimeout: startTimeout / .seconds(1), readTimeout: timeout / .seconds(1))
            reply = try JSONDecoder().decode(DaemonClientSuccessPayload<DeviceInputReply>.self, from: data).data
        } catch is CancellationError {
            throw CancellationError()
        } catch let error where Self.isSurelyNotSent(error) {
            return nil
        } catch {
            await DaemonClient.stopDaemon(paths: paths, timeout: 2)
            throw IOSDeviceInputError(.outcomeUnknown("sim-use-device-input did not confirm the input (\(error.localizedDescription))"))
        }
        // Another command can have replaced the process already.
        if let resident = reply.resident, !resident.isReusable, paths.readPidfile() == resident.pid {
            await DaemonClient.stopDaemon(paths: paths, timeout: 2)
        }
        return reply
    }

    private static func isSurelyNotSent(_ error: any Error) -> Bool {
        switch error {
        case is DaemonSocketError, is DaemonPaths.DaemonPathsError: true
        case let error as DaemonClientError:
            switch error {
            case .cannotLocateExecutable, .spawnFailed, .spawnTimedOut, .notDelivered: true
            // The server refused the request before it ran. Every other kind
            // can come from a request that ran.
            case .remote(_, let kind, _): kind == .permanent
            case .transportFailure(let operation, _, _): operation == "write"
            case .emptyResponse, .malformedResponse, .ambiguousExecution: false
            }
        default: false
        }
    }
}
