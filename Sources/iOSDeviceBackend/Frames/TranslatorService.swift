// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Connects to the service of one device that gives the positions, and keeps
/// its port for the next command. For about 1.2 seconds after the directory of
/// the services was opened, the device answers no `devicectl` query, and an
/// input needs these queries.
/// Measurements: docs/ai/070-device-ui-with-frames/002-actions.md
final class TranslatorService {
    struct Known: Codable, Equatable {
        /// Each new tunnel to the device has another address.
        let address: String
        let port: UInt16
    }

    /// `isRetry` tells that the connection before this one closed without an answer.
    typealias Connect = (_ isRetry: Bool) throws -> Int32
    typealias Directory = (_ address: String) throws -> (udid: String?, port: UInt16?, descriptor: Int32)

    private let udid: String
    private let address: String
    private let file: URL
    private let directory: Directory
    private let dial: (_ address: String, _ port: UInt16) throws -> Int32
    private var known: Known?
    /// The device can remove the services when the directory closes.
    private var descriptor: Int32?

    init(
        udid: String, address: String, home: URL = OutlineCache.homeDirectory, directory: @escaping Directory = TranslatorService.open,
        dial: @escaping (String, UInt16) throws -> Int32 = RemoteServiceDirectory.connect
    ) {
        (self.udid, self.address, self.directory, self.dial) = (udid, address, directory, dial)
        file = OutlineCache.directory(for: udid, home: home).appendingPathComponent("position-service.json")
        known = (try? JSONDecoder().decode(Known.self, from: Data(contentsOf: file))).flatMap { $0.address == address ? $0 : nil }
    }

    deinit { if let descriptor { close(descriptor) } }

    func connect(isRetry: Bool = false) throws -> Int32 {
        // A port from an earlier command can belong to another service now.
        if isRetry, descriptor == nil { forget() }
        if let known {
            if let connection = try? dial(address, known.port) { return connection }
            forget()
        }
        let found = try directory(address)
        if let descriptor { close(descriptor) }
        descriptor = found.descriptor
        guard found.udid == udid else { throw RemoteServiceDirectory.Failure("the tunnel goes to a different device") }
        guard let port = found.port else {
            throw DeviceScreenReader.Unavailable(reason: "The device does not offer the service that gives the positions")
        }
        let connection = try dial(address, port)
        remember(Known(address: address, port: port))
        return connection
    }

    /// For a port that did not answer as this service.
    func forget() {
        known = nil
        try? FileManager.default.removeItem(at: file)
    }

    /// Without the file, the next command only has to look again.
    private func remember(_ known: Known) {
        self.known = known
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? JSONEncoder().encode(known).write(to: file, options: .atomic)
    }

    private static func open(address: String) throws -> (udid: String?, port: UInt16?, descriptor: Int32) {
        let (directory, descriptor) = try RemoteServiceDirectory.open(address: address)
        return (directory.udid, try? directory.port(of: TranslatorSession.serviceName), descriptor)
    }
}
