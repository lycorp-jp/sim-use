// SPDX-License-Identifier: Apache-2.0
import Darwin
import Foundation
import SimUseCore

struct SkillUpdater {
    private let home: URL
    let config: URL
    private let version: String?
    private let source: URL?
    private let legacy: [String: String]
    private let logicalHome: URL

    init(home: URL, config: URL, version: String?, source: URL?, legacy: [String: String] = SkillTree.legacy) {
        // HOME itself may be a link. Foundation can turn /private/var back
        // into /var, so use the POSIX path for O_NOFOLLOW_ANY.
        let physical = home.physicalDirectory
        self.logicalHome = home
        self.home = physical
        self.config = config.rebased(from: home, to: physical)
        self.version = version.flatMap(ReleaseVersion.normalize)
        self.source = source
        self.legacy = legacy
    }

    private var defaults: [String] {
        [".claude", ".agents"].map { home.appendingPathComponent($0 + "/skills/sim-use").path }
    }

    private func newer(_ version: String, than installed: String) -> Bool {
        guard let old = ReleaseVersion.normalize(installed) else { return false }
        return old.compare(version, options: .numeric) == .orderedAscending
    }

    func install(at target: URL, custom: Bool, force: Bool) throws {
        let target = target.rebased(from: logicalHome, to: home)
        guard let source else { throw CocoaError(.fileReadNoSuchFile) }
        let tree = try SkillTree(source)
        let parent = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let destination = parent.physicalDirectory.appendingPathComponent(target.lastPathComponent)
        // A custom path may alias a built-in directory. Keep it manual even
        // if the one-time migration later encounters its physical location.
        let path = custom ? destination.path : target.path
        try SkillRegistry.record(in: config, path: path) {
            let exists = FileManager.default.fileExists(atPath: destination.path)
            if exists && !force { throw CocoaError(.fileWriteFileExists) }
            try tree.install(at: destination, replacing: exists)
            let receipt = version.map { SkillRegistry.Receipt(version: $0, digest: tree.digest) }
            return .init(installed: receipt, manual: custom || version == nil)
        }
    }

    func uninstall(at target: URL, custom: Bool = false) throws {
        let target = target.rebased(from: logicalHome, to: home)
        let parent = target.deletingLastPathComponent()
        let path = custom ? parent.physicalDirectory.appendingPathComponent(target.lastPathComponent).path : target.path
        try SkillRegistry.record(in: config, path: path) {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            return nil
        }
    }

    func check(interactive: Bool, notify: (String) -> Void) {
        guard let version, let snapshot = try? SkillRegistry.read(from: config) else { return }
        // No directory walks, locks or writes for up-to-date copies.
        if snapshot.migrated && !snapshot.entries.values.contains(where: { needsCheck($0, version, interactive) }) {
            return
        }
        if snapshot.entries.isEmpty && !defaults.contains(where: { !missing($0) }) { return }

        var hints: [String] = []
        do {
            try SkillRegistry.modify(in: config, wait: false) { registry in
                if !registry.migrated {
                    for path in defaults where registry.entries[path] == nil && !missing(path) {
                        registry.entries[path] = .init()
                    }
                    registry.migrated = true
                }
                for path in registry.entries.keys.sorted() {
                    guard var entry = registry.entries[path], needsCheck(entry, version, interactive) else { continue }
                    if missing(path) {
                        registry.entries.removeValue(forKey: path)
                        continue
                    }
                    let target = URL(fileURLWithPath: path)
                    let warning: String?
                    if entry.manual || !defaults.contains(path) {
                        warning = "Review this custom or development installation before updating it."
                    } else {
                        do {
                            warning = try refresh(target, version: version, entry: &entry, registry: &registry)
                        } catch {
                            // An inaccessible client must not block another installation.
                            continue
                        }
                    }
                    if warning != nil { entry.reviewed = version }
                    if let warning, interactive {
                        entry.notified = version
                        hints.append("sim-use skill at \(path) was left unchanged. \(warning)\n")
                    }
                    registry.entries[path] = entry
                }
            }
            // Record the hint before printing it, even with concurrent clients.
            for hint in hints { notify(hint) }
        } catch {
            // A device command must also work with a locked or read-only home.
        }
    }

    private func missing(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0 && errno == ENOENT
    }

    private func needsCheck(_ entry: SkillRegistry.Entry, _ version: String, _ interactive: Bool) -> Bool {
        if entry.notified == version || (!interactive && entry.reviewed == version) { return false }
        return entry.pending != nil || (entry.installed.map { newer(version, than: $0.version) } ?? true)
    }

    private func refresh(_ target: URL, version: String, entry: inout SkillRegistry.Entry,
                         registry: inout SkillRegistry) throws -> String? {
        let client = target.path == defaults.first ? "claude" : "agents"
        let review = "Review local files before running sim-use init --client \(client) --force to replace them."
        let digest: String
        do {
            digest = try SkillTree.installedDigest(target)
        } catch let error as POSIXError where error.code == .ELOOP || error.code == .ENOTDIR {
            return "Check the linked installation with its owner."
        } catch let error as CocoaError where [.fileReadCorruptFile, .fileReadNoSuchFile, .fileReadUnsupportedScheme].contains(error.code) {
            return review
        }
        if let pending = entry.pending, pending.digest == digest {
            entry.installed = pending
            entry.pending = nil
        }
        if entry.installed == nil, let previous = legacy[digest] {
            entry.installed = .init(version: previous, digest: digest)
        }
        guard let previous = entry.installed, previous.digest == digest else { return review }
        entry.pending = nil
        guard newer(version, than: previous.version) else { return nil }

        guard let source else { throw CocoaError(.fileReadNoSuchFile) }
        let tree = try SkillTree(source)
        let receipt = SkillRegistry.Receipt(version: version, digest: tree.digest)
        if digest != tree.digest {
            entry.pending = receipt
            registry.entries[target.path] = entry
            try registry.save(in: config)
            try tree.install(at: target, replacing: true, expected: digest)
        }
        entry = .init(installed: receipt)
        return nil
    }
}

private extension URL {
    var physicalDirectory: URL {
        guard let resolved = realpath(path, nil) else { return self }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    func rebased(from original: URL, to physical: URL) -> URL {
        let prefix = original.path + "/"
        guard path.hasPrefix(prefix) else { return self }
        return physical.appendingPathComponent(String(path.dropFirst(prefix.count)))
    }
}
