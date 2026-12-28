// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Canonical writer for the `sim-use` `--json` envelope. One shape on
/// success (`{ok: true, data: ...}`) and one on failure
/// (`{ok: false, error: "...", hint: "..."?}`), compact + sorted keys
/// so downstream `jq` / LLM pipelines see a stable schema regardless
/// of which CLI surface produced the output (top-level cross-platform
/// verb, `sim-use ios <verb>`, or `sim-use android <verb>`).
///
/// Backends that conform to `SimUseExecutableCommand` get this for
/// free through the protocol-default `run()`. Android verbs are bare
/// `ParsableCommand`s (the daemon path is iOS-only) and call into
/// this writer directly from their own `run()`.
public enum JSONEnvelopeWriter {
    /// Emit `{ok: true, data: <payload>}` followed by a single LF.
    /// When `processAdvisory` carries process-liveness events it nests
    /// under the `process` key (issue #81); a per-command `advisory`
    /// nests under the `advisory` key. Nil (or, for process, empty)
    /// advisories are omitted so the baseline envelope shape is
    /// unchanged.
    public static func writeSuccess<T: Encodable>(
        _ data: T,
        processAdvisory: ProcessAdvisory? = nil,
        advisory: CommandAdvisory? = nil,
        stats: OperationStats.Report? = nil,
        to handle: FileHandle = .standardOutput
    ) throws {
        try writeSuccess(data, processAdvisory: processAdvisory, advisory: advisory, keyguard: nil, stats: stats, to: handle)
    }

    static func writeSuccess<T: Encodable>(
        _ data: T,
        processAdvisory: ProcessAdvisory? = nil,
        advisory: CommandAdvisory? = nil,
        keyguard: KeyguardNotice?,
        stats: OperationStats.Report? = nil,
        to handle: FileHandle = .standardOutput
    ) throws {
        let encoded = try encodeSuccess(data, processAdvisory: processAdvisory, advisory: advisory, keyguard: keyguard, stats: stats)
        OutputStreamWriter.write(encoded + Data([0x0A]), to: handle)
    }

    /// Emit `{ok: false, error: "...", hint?: "..."}` followed by a
    /// single LF. `hint` is omitted when the error does not conform
    /// to `HintProviding`. The encode itself cannot fail in practice
    /// (Encodable strings always succeed), but stays non-throwing so
    /// callers can use it inside their own `catch` blocks without
    /// nesting another `do`.
    /// An `ActionFailure` adds `sent`, and `settle` when the screen was
    /// watched after the action. A `UsageError` adds `usage: true`. A
    /// `CodeProviding` error adds `code`.
    public static func writeError(
        _ error: Error,
        processAdvisory: ProcessAdvisory? = nil,
        advisory: CommandAdvisory? = nil,
        stats: OperationStats.Report? = nil,
        to handle: FileHandle = .standardOutput
    ) {
        writeError(error, processAdvisory: processAdvisory, advisory: advisory, keyguard: nil, stats: stats, to: handle)
    }

    static func writeError(
        _ error: Error,
        processAdvisory: ProcessAdvisory? = nil,
        advisory: CommandAdvisory? = nil,
        keyguard: KeyguardNotice?,
        stats: OperationStats.Report? = nil,
        to handle: FileHandle = .standardOutput
    ) {
        guard let encoded = try? encodeError(error, processAdvisory: processAdvisory, advisory: advisory, keyguard: keyguard, stats: stats) else { return }
        OutputStreamWriter.write(encoded + Data([0x0A]), to: handle)
    }

    /// Direct access for callers that need the encoded bytes without
    /// writing to a `FileHandle` (used by tests to snapshot the wire
    /// shape).
    public static func encodeSuccess<T: Encodable>(
        _ data: T,
        processAdvisory: ProcessAdvisory? = nil,
        advisory: CommandAdvisory? = nil,
        stats: OperationStats.Report? = nil
    ) throws -> Data {
        try encodeSuccess(data, processAdvisory: processAdvisory, advisory: advisory, keyguard: nil, stats: stats)
    }

    static func encodeSuccess<T: Encodable>(
        _ data: T,
        processAdvisory: ProcessAdvisory? = nil,
        advisory: CommandAdvisory? = nil,
        keyguard: KeyguardNotice?,
        stats: OperationStats.Report? = nil
    ) throws -> Data {
        try makeEncoder().encode(SuccessEnvelope(
            data: data,
            advisory: advisory,
            process: nonEmpty(processAdvisory),
            keyguard: keyguard,
            stats: stats
        ))
    }

    /// Drop an empty advisory so the `process` key never appears with no
    /// content.
    private static func nonEmpty(_ advisory: ProcessAdvisory?) -> ProcessAdvisory? {
        guard let advisory, !advisory.isEmpty else { return nil }
        return advisory
    }

    /// Direct access for tests; see `encodeSuccess`.
    public static func encodeError(
        _ error: Error,
        processAdvisory: ProcessAdvisory? = nil,
        advisory: CommandAdvisory? = nil,
        stats: OperationStats.Report? = nil
    ) throws -> Data {
        try encodeError(error, processAdvisory: processAdvisory, advisory: advisory, keyguard: nil, stats: stats)
    }

    static func encodeError(
        _ error: Error,
        processAdvisory: ProcessAdvisory? = nil,
        advisory: CommandAdvisory? = nil,
        keyguard: KeyguardNotice?,
        stats: OperationStats.Report? = nil
    ) throws -> Data {
        let failure = error as? ActionFailure
        let envelope = ErrorEnvelope(
            error: error.localizedDescription,
            hint: (error as? HintProviding)?.hint,
            code: (error as? CodeProviding)?.code,
            sent: failure?.sent,
            settle: failure?.settle,
            usage: error is UsageError ? true : nil,
            advisory: advisory,
            process: nonEmpty(processAdvisory),
            keyguard: keyguard,
            stats: stats
        )
        return try makeEncoder().encode(envelope)
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

private struct SuccessEnvelope<T: Encodable>: Encodable {
    let ok: Bool = true
    let data: T
    let advisory: CommandAdvisory?
    let process: ProcessAdvisory?
    let keyguard: KeyguardNotice?
    let stats: OperationStats.Report?

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ok, forKey: .ok)
        try container.encode(data, forKey: .data)
        if let advisory { try container.encode(advisory, forKey: .advisory) }
        if let process { try container.encode(process, forKey: .process) }
        if let keyguard {
            try container.encode(true, forKey: .keyguard)
            try container.encode(keyguard, forKey: .keyguardAt)
        }
        if let stats { try container.encode(stats, forKey: .stats) }
    }

    private enum CodingKeys: String, CodingKey { case ok, data, advisory, process, keyguard, keyguardAt, stats }
}

private struct ErrorEnvelope: Encodable {
    let ok: Bool = false
    let error: String
    let hint: String?
    let code: String?
    let sent: Bool?
    let settle: ActionObservation?
    let usage: Bool?
    let advisory: CommandAdvisory?
    let process: ProcessAdvisory?
    let keyguard: KeyguardNotice?
    let stats: OperationStats.Report?

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ok, forKey: .ok)
        try container.encode(error, forKey: .error)
        if let hint { try container.encode(hint, forKey: .hint) }
        if let code { try container.encode(code, forKey: .code) }
        if let sent { try container.encode(sent, forKey: .sent) }
        if let settle { try container.encode(settle, forKey: .settle) }
        if let usage { try container.encode(usage, forKey: .usage) }
        if let advisory { try container.encode(advisory, forKey: .advisory) }
        if let process { try container.encode(process, forKey: .process) }
        if let keyguard {
            try container.encode(true, forKey: .keyguard)
            try container.encode(keyguard, forKey: .keyguardAt)
        }
        if let stats { try container.encode(stats, forKey: .stats) }
    }

    private enum CodingKeys: String, CodingKey { case ok, error, hint, code, sent, settle, usage, advisory, process, keyguard, keyguardAt, stats }
}
