// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Line-delimited JSON protocol spoken between the daemon server and its
/// clients. The same envelope shape is reused for the `--json` flag so
/// agents consuming CLI output and agents talking to the daemon share a
/// single parser.
///
/// Wire framing: one JSON object per line, terminated by `\n`. No length
/// prefix, no multiplexing in v1 — clients send one request at a time and
/// read until newline for the matching response.
public enum DaemonProtocol {
    public static let version: Int = 1

    public enum ManagementCommand: String {
        case ping = "_ping"
        case stop = "_stop"
    }
}

public struct DaemonRequest: Codable {
    public let id: String?
    public let cmd: String
    public let args: [String]
    /// Connection identity of the client that sent a business request
    /// (see `DaemonClient.connectionIdentityProvider`). The daemon runs
    /// the request only when it equals its own startup identity.
    /// Omitted from the wire when nil.
    public let connectionIdentity: String?
    /// The client wants the operation counts (`SIM_USE_STATS=1`). It is part
    /// of the request because a running daemon has the environment of the
    /// client that started it. Omitted from the wire when false.
    public let stats: Bool

    public init(id: String? = nil, cmd: String, args: [String] = [], connectionIdentity: String? = nil, stats: Bool = false) {
        self.id = id
        self.cmd = cmd
        self.args = args
        self.connectionIdentity = connectionIdentity
        self.stats = stats
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id)
        self.cmd = try container.decode(String.self, forKey: .cmd)
        self.args = try container.decodeIfPresent([String].self, forKey: .args) ?? []
        self.connectionIdentity = try container.decodeIfPresent(String.self, forKey: .connectionIdentity)
        self.stats = try container.decodeIfPresent(Bool.self, forKey: .stats) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let id { try container.encode(id, forKey: .id) }
        try container.encode(cmd, forKey: .cmd)
        try container.encode(args, forKey: .args)
        if let connectionIdentity { try container.encode(connectionIdentity, forKey: .connectionIdentity) }
        if stats { try container.encode(stats, forKey: .stats) }
    }

    private enum CodingKeys: String, CodingKey { case id, cmd, args, connectionIdentity, stats }
}

public struct DaemonSuccessResponse<Data: Encodable>: Encodable {
    public let id: String?
    public let ok: Bool
    public let data: Data
    /// Optional process-liveness advisory (issue #81). Additive and
    /// backward-compatible: omitted from the wire when nil, so older
    /// clients simply don't see it. Encodes under the `process` key.
    public let processAdvisory: ProcessAdvisory?
    /// Per-command advisory hoisted out of the result (see
    /// `CommandAdvisoryProviding`). Encodes under the `advisory` key.
    public let advisory: CommandAdvisory?
    var keyguard: KeyguardNotice?
    /// The operation counts, when the request asked for them.
    public let stats: OperationStats.Report?

    public init(
        id: String? = nil,
        data: Data,
        processAdvisory: ProcessAdvisory? = nil,
        advisory: CommandAdvisory? = nil,
        stats: OperationStats.Report? = nil
    ) {
        self.id = id
        self.ok = true
        self.data = data
        self.processAdvisory = processAdvisory
        self.advisory = advisory
        self.stats = stats
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let id { try container.encode(id, forKey: .id) }
        try container.encode(ok, forKey: .ok)
        try container.encode(data, forKey: .data)
        if let advisory { try container.encode(advisory, forKey: .advisory) }
        if let processAdvisory, !processAdvisory.isEmpty { try container.encode(processAdvisory, forKey: .process) }
        try container.encodeIfPresent(keyguard, forKey: .keyguard)
        if let stats { try container.encode(stats, forKey: .stats) }
    }

    private enum CodingKeys: String, CodingKey { case id, ok, data, advisory, process, keyguard, stats }
}

public struct DaemonErrorResponse: Encodable {
    public let id: String?
    public let ok: Bool
    public let error: String
    public let kind: DaemonErrorKind
    public let hint: String?
    /// Whether the action was sent, for an error that knows it
    /// (`ActionFailure`). Omitted from the wire when nil.
    public let sent: Bool?
    let code: String?

    public init(
        id: String? = nil,
        error: String,
        kind: DaemonErrorKind = .other,
        hint: String? = nil,
        sent: Bool? = nil
    ) {
        self.init(id: id, error: error, kind: kind, hint: hint, sent: sent, code: nil)
    }

    init(
        id: String? = nil,
        error: String,
        kind: DaemonErrorKind = .other,
        hint: String? = nil,
        sent: Bool? = nil,
        code: String?
    ) {
        self.id = id
        self.ok = false
        self.error = error
        self.kind = kind
        self.hint = hint
        self.sent = sent
        self.code = code
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let id { try container.encode(id, forKey: .id) }
        try container.encode(ok, forKey: .ok)
        try container.encode(error, forKey: .error)
        try container.encode(kind, forKey: .kind)
        if let hint { try container.encode(hint, forKey: .hint) }
        if let sent { try container.encode(sent, forKey: .sent) }
        try container.encodeIfPresent(code, forKey: .code)
    }

    private enum CodingKeys: String, CodingKey { case id, ok, error, kind, hint, sent, code }
}

/// Error classification that tells the client whether retry is worthwhile.
public enum DaemonErrorKind: String, Codable {
    case permanent
    case transientBooting = "transient_booting"
    case staleSimulator = "stale_simulator"
    case other

    public static func classify(_ error: Error) -> DaemonErrorKind {
        let message = error.localizedDescription
        if message.contains("as it is not booted")
            || message.contains("No translation object returned for simulator") {
            return .transientBooting
        }
        if isStaleSimulatorMessage(message) {
            return .staleSimulator
        }
        return .other
    }

    public static func isStaleSimulatorMessage(_ message: String) -> Bool {
        if message.contains("not found in set") {
            return true
        }
        if message.contains("is not booted. Current state") {
            return true
        }
        // Android: adb reports an unknown device as `adb: device 'X'
        // not found`. Without classifying this as stale, a request for
        // a bogus UDID (typo, killed emulator) spawns a daemon that
        // then survives the error and stays around as a zombie. iOS
        // already shuts the daemon down on stale handles; mirror that
        // here so the Android side has the same self-clean property.
        if message.contains("adb: device '") && message.contains("' not found") {
            return true
        }
        return false
    }
}

public struct DaemonPingData: Codable {
    public let pid: Int32
    public let uptimeSeconds: Double
    public let protocolVersion: Int
    public let simUseVersion: String
    public let udid: String
    /// Connection identity the daemon was started under (see
    /// `DaemonClient.connectionIdentityProvider`). Nil for targets
    /// without one and for daemons that predate the field.
    public let connectionIdentity: String?

    public init(pid: Int32, uptimeSeconds: Double, protocolVersion: Int, simUseVersion: String, udid: String, connectionIdentity: String? = nil) {
        self.pid = pid
        self.uptimeSeconds = uptimeSeconds
        self.protocolVersion = protocolVersion
        self.simUseVersion = simUseVersion
        self.udid = udid
        self.connectionIdentity = connectionIdentity
    }
}
