// SPDX-License-Identifier: Apache-2.0
import Darwin
import Foundation

/// Keep the previous receipt until the directory exchange has committed.
/// See docs/ai/025-skill-updates/000-plan.md.
struct SkillRegistry: Codable, Equatable {
    struct Receipt: Codable, Equatable {
        let version: String
        let digest: String
    }

    struct Entry: Codable, Equatable {
        var installed: Receipt?
        var manual = false
        var pending: Receipt?
        var reviewed: String?
        var notified: String?
    }

    var schema = 1
    var migrated = false
    var entries: [String: Entry] = [:]

    private static let maxBytes = 64 * 1024

    static func read(from directory: URL) throws -> Self {
        let file = directory.appendingPathComponent("skills.json")
        let fd = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else {
            if errno == ENOENT { return Self() }
            throw CocoaError(.fileReadNoPermission)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              let data = try handle.read(upToCount: maxBytes + 1), data.count <= maxBytes else { throw CocoaError(.fileReadCorruptFile) }
        let state = try JSONDecoder().decode(Self.self, from: data)
        guard state.schema == 1 else { throw CocoaError(.fileReadUnknown) }
        return state
    }

    func save(in directory: URL) throws {
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        try data.write(to: directory.appendingPathComponent("skills.json"), options: .atomic)
    }

    /// Explicit init still works if only the installation directory is writable.
    /// Never retry a failed file operation or apply it twice after a save error.
    static func record(in directory: URL, path: String, change: () throws -> Entry?) throws {
        var started = false
        var completed = false
        do {
            try modify(in: directory, wait: true) { state in
                started = true
                state.entries[path] = try change()
                completed = true
            }
        } catch {
            if !started { _ = try change() }
            else if !completed { throw error }
        }
    }

    static func modify(in directory: URL, wait: Bool, _ body: (inout Self) throws -> Void) throws {
        // HOME has already been resolved. Never create intermediate
        // directories through a link or change permissions on existing state.
        guard mkdir(directory.path, 0o700) == 0 || errno == EEXIST else {
            throw CocoaError(.fileWriteNoPermission)
        }
        // Lock a stable inode. Each atomic write replaces the JSON inode.
        let file = directory.appendingPathComponent("skills.lock")
        let fd = open(file.path, O_CREAT | O_RDWR | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_nlink == 1, flock(fd, wait ? LOCK_EX : LOCK_EX | LOCK_NB) == 0 else {
            throw CocoaError(.fileWriteNoPermission)
        }
        defer { flock(fd, LOCK_UN) }
        let original = try read(from: directory)
        var state = original
        try body(&state)
        if state != original { try state.save(in: directory) }
    }
}
