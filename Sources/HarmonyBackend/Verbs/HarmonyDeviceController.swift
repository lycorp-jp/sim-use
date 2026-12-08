// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

public final class HarmonyDeviceController: Sendable {
    public let hdc: Hdc
    let cacheHome: URL
    private let uiTransport: (any HarmonyTransport & Sendable)?
    public static let shared = HarmonyDeviceController()
    public init(hdc: Hdc = Hdc(), uiTransport: (any HarmonyTransport & Sendable)? = nil,
                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.hdc = hdc
        self.uiTransport = uiTransport
        cacheHome = home
    }
    public func client(serial: String) -> UITestClient { UITestClient(serial: serial, transport: uiTransport ?? hdc) }

    func snapshotFile(serial: String) -> URL {
        HarmonyAliasSnapshot.file(home: cacheHome, server: Hdc.connectionIdentity(environment: hdc.environment), serial: serial)
    }

    func save(_ snapshot: HarmonyAliasSnapshot, serial: String) throws {
        let url = snapshotFile(serial: serial)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(snapshot).write(to: url, options: .atomic)
    }

    func loadSnapshot(serial: String) throws -> HarmonyAliasSnapshot {
        do {
            let snapshot = try JSONDecoder().decode(HarmonyAliasSnapshot.self, from: Data(contentsOf: snapshotFile(serial: serial)))
            // 磁盘缓存也须满足 dumpLayout 的坐标范围，才能安全计算矩形边界。
            guard snapshot.targets.allSatisfy({ target in
                let f = target.frame
                return (-1_000_000...1_000_000).contains(f.x) && (-1_000_000...1_000_000).contains(f.y)
                    && (0...2_000_000).contains(f.width) && (0...2_000_000).contains(f.height)
            }) else { throw HarmonyAliasSnapshot.staleError() }
            return snapshot
        } catch {
            throw HarmonyError("Could not read the Harmony alias snapshot for this device.",
                               hint: "Run describe-ui for this device and hdc server before using an alias.")
        }
    }

    public func listUnifiedDevices() throws -> [Device] {
        // `list targets` itself lists connected targets only; do not invent offline records.
        try hdc.listTargets().map {
            Device(udid: $0, name: $0, platform: .harmony, kind: .physical, state: "device", runtime: "HarmonyOS")
        }
    }

    public func describeUI(serial: String, options: HarmonyOutlineRenderer.RendererOptions = .default,
                           includeRaw: Bool = true) throws -> DescribeUIResult {
        let data = try client(serial: serial).dumpLayout()
        let roots = try HarmonyLayoutNode.decode(data)
        let (outline, snapshot) = try HarmonyOutlineRenderer.renderSnapshot(roots: roots, options: options)
        try save(snapshot, serial: serial)
        return DescribeUIResult(platform: .harmony, raw: includeRaw ? try JSONValue.decode(from: data) : nil,
                                outline: outline.text, entries: outline.entries, lists: outline.lists,
                                screen: outline.screen, appLabel: outline.appLabel,
                                appPackage: HarmonyOutlineRenderer.appPackage(roots: roots))
    }

    public func appSnapshot(serial: String) throws -> AppSnapshot {
        let result = try hdc.shell(serial: serial, args: ["ps", "-A", "-o", "PID,NAME"])
        return try Self.parseProcesses(result.stdout)
    }

    public static func parseProcesses(_ output: String) throws -> AppSnapshot {
        var foundHeader = false
        var apps: [Int: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            if fields.first?.hasPrefix("#") == true { continue }
            guard fields.count == 2 else {
                throw HarmonyError("Unrecognized Harmony process list; app state is unknown.")
            }
            let name = fields[1].trimmingCharacters(in: .whitespaces)
            if fields[0] == "PID", name == "NAME" { foundHeader = true; continue }
            guard foundHeader, let pid = Int(fields[0]), pid > 0, !name.isEmpty else {
                throw HarmonyError("Unrecognized Harmony process list; app state is unknown.")
            }
            guard name.contains("."), !name.contains(":"), !name.contains("/") else { continue }
            apps[pid] = name
        }
        guard foundHeader else { throw HarmonyError("Harmony process list has no PID/NAME header.") }
        return AppSnapshot(appsByPid: apps)
    }
}
