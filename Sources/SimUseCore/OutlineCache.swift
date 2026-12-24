// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Reads and writes the `@N` / `#N` alias cache used by tap/swipe/type
/// when a positional argument starts with `@` or `#`.
///
/// The cache is a tiny JSON document at `~/.sim-use/<udid>/last-outline.json`
/// written every time `describe-ui` finishes a successful snapshot. Both
/// iOS and Android backends share this code so cross-platform skills can
/// resolve aliases uniformly. See `DESCRIBE_UI_OUTLINE.md` §5 for the
/// normative schema.
public enum OutlineCache {
    public static let currentVersion = 1

    public struct Payload: Codable, Equatable, Sendable {
        public let version: Int
        public let udid: String
        public let capturedAt: String       // ISO-8601, second precision, UTC
        public let screen: Size
        public let entries: [Entry]
        /// Calibrated interface orientation at capture time (iOS
        /// `DisplayOrientation` raw value; nil on Android and in caches
        /// written before the field existed). Diagnostic — coordinates
        /// in `entries` are always UI space regardless.
        public let orientation: String?
        public let snapshotId: String?
        public let appPackage: String?
        public let processID: Int?
        /// The highest `@N` given since the last `ui`, when an action
        /// wrote this table. A number is not given twice before the next
        /// `ui`, also when the element that had it is gone. Nil in a
        /// table that `ui` wrote: there it is the highest of the entries.
        public let highestNumber: Int?
        /// The `--deep-read` of the last `ui`, on iOS simulators. Reads that are
        /// compared with this one use it too.
        public let deepRead: DeepReadMode?

        public init(
            version: Int,
            udid: String,
            capturedAt: String,
            screen: Size,
            entries: [Entry],
            orientation: String? = nil,
            snapshotId: String? = nil,
            appPackage: String? = nil,
            processID: Int? = nil,
            highestNumber: Int? = nil,
            deepRead: DeepReadMode? = nil
        ) {
            self.version = version
            self.udid = udid
            self.capturedAt = capturedAt
            self.screen = screen
            self.entries = entries
            self.orientation = orientation
            self.snapshotId = snapshotId
            self.appPackage = appPackage
            self.processID = processID
            self.highestNumber = highestNumber
            self.deepRead = deepRead
        }

        public struct Size: Codable, Equatable, Sendable {
            public let width: Int
            public let height: Int
            public init(width: Int, height: Int) {
                self.width = width
                self.height = height
            }
        }

        public struct Entry: Codable, Equatable, Sendable {
            public let aliases: Outline.Aliases
            public let role: String
            public let label: String
            public let uniqueId: String?
            public let resourceId: String?
            public let sourceIndex: Int?
            public let states: [String]?
            public let region: Outline.Region?
            /// A fingerprint of the entry's value, for comparing a later
            /// read with this one. The value itself is not stored: it can
            /// be the content of a text field. Nil when the entry has no
            /// value and in caches written before the field existed.
            public let valueDigest: String?
            public let x: Int
            public let y: Int
            /// Full frame width / height preserved for future swipe
            /// commands and caller diagnostics.
            public let w: Int
            public let h: Int
            /// The point to touch when it is not the centre (`x`, `y`).
            public let touch: Outline.Point?
            /// True when only a deep read finds the element.
            public let deep: Bool?

            /// Where a tap on this entry goes.
            public var touchX: Int { touch?.x ?? x }
            public var touchY: Int { touch?.y ?? y }

            public init(
                aliases: Outline.Aliases,
                role: String,
                label: String,
                x: Int,
                y: Int,
                w: Int,
                h: Int,
                uniqueId: String? = nil,
                resourceId: String? = nil,
                sourceIndex: Int? = nil,
                states: [String]? = nil,
                region: Outline.Region? = nil,
                valueDigest: String? = nil,
                touch: Outline.Point? = nil,
                deep: Bool? = nil
            ) {
                self.aliases = aliases
                self.role = role
                self.label = label
                self.x = x
                self.y = y
                self.w = w
                self.h = h
                self.uniqueId = uniqueId
                self.resourceId = resourceId
                self.sourceIndex = sourceIndex
                self.states = states
                self.region = region
                self.valueDigest = valueDigest
                self.touch = touch
                self.deep = deep
            }
        }
    }

    // MARK: - Paths

    public static func directory(for udid: String, home: URL = homeDirectory) -> URL {
        home
            .appendingPathComponent(".sim-use", isDirectory: true)
            .appendingPathComponent(udid, isDirectory: true)
    }

    public static func file(for udid: String, home: URL = homeDirectory) -> URL {
        directory(for: udid, home: home).appendingPathComponent("last-outline.json")
    }

    // MARK: - Write

    public static func write(
        outline: Outline,
        udid: String,
        capturedAt: Date = Date(),
        orientation: String? = nil,
        home: URL = homeDirectory
    ) throws {
        let payload = makePayload(outline: outline, udid: udid, capturedAt: capturedAt, orientation: orientation)
        try writePayload(payload, udid: udid, home: home)
    }

    public static func makePayload(
        outline: Outline,
        udid: String,
        capturedAt: Date = Date(),
        orientation: String? = nil,
        appPackage: String? = nil,
        processID: Int? = nil,
        deepRead: DeepReadMode? = nil
    ) -> Payload {
        let entries = outline.entries.enumerated().map { index, entry -> Payload.Entry in
            let cx = entry.frame.x + entry.frame.width / 2
            let cy = entry.frame.y + entry.frame.height / 2
            return Payload.Entry(
                aliases: entry.aliases,
                role: entry.role,
                label: entry.label,
                x: cx,
                y: cy,
                w: entry.frame.width,
                h: entry.frame.height,
                uniqueId: entry.uniqueId,
                resourceId: entry.resourceId,
                sourceIndex: outline.sourceIndices.indices.contains(index) ? outline.sourceIndices[index] : nil,
                states: Self.cachedStates(entry.states),
                region: entry.region,
                valueDigest: entry.value.map(OutlineDiff.digest),
                touch: entry.touch,
                deep: entry.deep
            )
        }
        return Payload(
            version: currentVersion,
            udid: udid,
            capturedAt: isoFormatter.string(from: capturedAt),
            screen: Payload.Size(width: outline.screen.width, height: outline.screen.height),
            entries: entries,
            orientation: orientation,
            snapshotId: UUID().uuidString,
            appPackage: appPackage,
            processID: processID,
            deepRead: deepRead
        )
    }

    /// The state tags without the iOS `value="…"` tag: the value is kept
    /// as a fingerprint only.
    static func cachedStates(_ states: [String]) -> [String]? {
        let kept = states.filter { !$0.hasPrefix("value=") }
        return kept.isEmpty ? nil : kept
    }

    public static func writePayload(_ payload: Payload, udid: String, home: URL = homeDirectory) throws {
        let dir = directory(for: udid, home: home)
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(payload)

        let target = file(for: udid, home: home)
        let tempURL = dir.appendingPathComponent("last-outline.json.\(UUID().uuidString).tmp")
        // `defer` cleans up the temp file even when `replaceItemAt`
        // throws (mid-write power loss, permissions flip on the
        // target dir, etc.). Without this guard the cache directory
        // could accumulate `.tmp` files indefinitely. `try?` is
        // intentional — the temp may already be gone after a
        // successful replace, and the cleanup itself is best-effort.
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try data.write(to: tempURL, options: [.atomic])
        #if canImport(Darwin)
        _ = try FileManager.default.replaceItemAt(target, withItemAt: tempURL)
        #else
        // swift-corelibs-foundation's `replaceItemAt` fails with "file
        // doesn't exist" whether or not the target exists, so replace it
        // with rename(2) — the same atomic swap, created or overwritten.
        guard rename(tempURL.path, target.path) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSFilePathErrorKey: target.path,
                NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(errno)),
            ])
        }
        #endif
    }

    // MARK: - Read

    public enum ReadError: LocalizedError {
        case missing(path: String, udid: String)
        case corrupt(path: String, underlying: Error)
        case versionMismatch(path: String, got: Int, expected: Int)
        case udidMismatch(path: String, expected: String, got: String)

        public var errorDescription: String? {
            switch self {
            case .missing(_, let udid):
                return "No describe-ui snapshot for UDID \(udid). Run `sim-use describe-ui --device \(udid)` first."
            case .corrupt(_, let underlying):
                return "Outline cache is corrupt (\(underlying.localizedDescription)). Re-run `sim-use describe-ui`."
            case .versionMismatch(_, let got, let expected):
                return "Outline cache version mismatch (got \(got), expected \(expected)). Re-run `sim-use describe-ui`."
            case .udidMismatch(_, let expected, let got):
                return "Outline cache UDID mismatch (cache: \(got), requested: \(expected)). Re-run `sim-use describe-ui`."
            }
        }
    }

    /// Removes the cached snapshot so the next `@N` lookup fails with
    /// `ReadError.missing` instead of reusing coordinates captured before
    /// the screen changed shape (a fold or a rotation). A missing file is
    /// not an error.
    public static func invalidate(udid: String, home: URL = homeDirectory) {
        try? FileManager.default.removeItem(at: file(for: udid, home: home))
    }

    public static func read(udid: String, home: URL = homeDirectory) throws -> Payload {
        let url = file(for: udid, home: home)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ReadError.missing(path: url.path, udid: udid)
        }
        let data: Data
        let payload: Payload
        do {
            data = try Data(contentsOf: url)
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw ReadError.corrupt(path: url.path, underlying: error)
        }
        guard payload.version == currentVersion else {
            throw ReadError.versionMismatch(path: url.path, got: payload.version, expected: currentVersion)
        }
        guard payload.udid == udid else {
            throw ReadError.udidMismatch(path: url.path, expected: udid, got: payload.udid)
        }
        return payload
    }

    // MARK: - Helpers

    /// Default `~`. Must stay `public` because every public method
    /// (`directory(for:home:)`, `file(for:home:)`, `read`, `write`,
    /// etc.) references it as the default argument value — Swift
    /// requires defaulted public arguments to come from publicly-
    /// reachable expressions. External callers don't actually need
    /// to consume the property; the surface exists for the
    /// defaulted-argument indirection.
    public static let homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
}

extension OutlineCache.Payload {
    /// What a normal read of the same screen would have given.
    package var withoutDeepElements: Self {
        Self(
            version: version, udid: udid, capturedAt: capturedAt, screen: screen, entries: entries.filter { $0.deep != true },
            orientation: orientation, snapshotId: snapshotId, appPackage: appPackage, processID: processID,
            highestNumber: highestNumber, deepRead: deepRead
        )
    }
}
