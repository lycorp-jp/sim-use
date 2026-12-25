// SPDX-License-Identifier: Apache-2.0
import CryptoKit
import Darwin
import Foundation

/// A closed set of files. Extra files must change the fingerprint too, since
/// an exchange would otherwise discard them along with the old skill.
struct SkillTree {
    private let root: URL
    private let files: [String]
    let digest: String

    init(_ root: URL) throws {
        // Avoid loading an arbitrary user tree into memory on first use.
        var budget = 8 * 1024 * 1024
        var files: [String] = []
        func collect(_ directory: URL, prefix: String) throws {
            guard prefix.utf8.count < 1024 else { throw CocoaError(.fileReadCorruptFile) }
            let children = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            guard !children.isEmpty || directory.lastPathComponent == "__pycache__" else {
                throw CocoaError(.fileReadCorruptFile)
            }
            for child in children {
                let name = child.lastPathComponent
                let path = prefix + name
                var info = stat()
                guard lstat(child.path, &info) == 0 else { throw POSIXError(.EIO) }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    try collect(child, prefix: path + "/")
                case S_IFREG:
                    if name.hasSuffix(".pyc") { continue }
                    guard info.st_size <= budget, files.count < 1024,
                          !prefix.contains("__pycache__/") else { throw CocoaError(.fileReadCorruptFile) }
                    budget -= Int(info.st_size)
                    files.append(path)
                default:
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
            }
        }
        try collect(root, prefix: "")
        guard files.contains("SKILL.md") else { throw CocoaError(.fileReadNoSuchFile) }

        var hash = SHA256()
        files.sort()
        for path in files {
            let file = root.appendingPathComponent(path)
            hash.update(data: Data(path.utf8) + [0])
            hash.update(data: Data(SHA256.hash(data: try Data(contentsOf: file))))
        }
        self.digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        self.root = root
        self.files = files
    }

    /// Work in a sibling directory. RENAME_SWAP leaves the previous copy in
    /// the temporary directory. There is no delete-then-copy fallback.
    func install(at target: URL, replacing: Bool, expected: String? = nil) throws {
        let parent = target.deletingLastPathComponent()
        let manager = FileManager.default
        let fd = open(parent.path, O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        let stage = parent.appendingPathComponent(".sim-use-" + UUID().uuidString)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        for path in files {
            let copy = stage.appendingPathComponent(path)
            try manager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: root.appendingPathComponent(path), to: copy)
        }
        guard try SkillTree(stage).digest == digest else { throw CocoaError(.fileReadCorruptFile) }
        if let expected {
            guard try Self.installedDigest(target) == expected else { throw CocoaError(.fileWriteFileExists) }
        }
        let flags = replacing ? RENAME_SWAP : RENAME_EXCL
        guard renameatx_np(fd, stage.lastPathComponent, fd, target.lastPathComponent, UInt32(flags)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Reject links in *any* component, even when they point back into HOME.
    static func installedDigest(_ target: URL) throws -> String {
        let fd = open(target.path, O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        return try SkillTree(target).digest
    }

    // One-time migration. For each stable tag through v0.16.1, hash the
    // sorted relative UTF-8 paths, each followed by NUL and the 32 SHA-256
    // bytes of that file under skills/sim-use. New installs have receipts.
    static let legacy: [String: String] = [
        "e498c57a8a7fdd8f4a6d0fb60d42c03f1db862e7af9a8863cf4073e194705128": "0.16.1",
        "4a0f83c8d31c43f8a767c62f4c9d0aef1b9d12be7e10196a67c4ac202bd07ed3": "0.16.0",
        "41f99198a1386549bf509aca34fc2e0187b761200455847fa1a325481554da5d": "0.15.0",
        "a37429ee8416f1ed7a629b328e905802fdccfb034ad7385f448fdcb0cfcf6520": "0.14.0",
        "5bb175d8cb4ccd53e046cbc2efacbede686244db588b9645b426418faec16341": "0.13.0",
        "8095272842d4d5ee08716694587cbc121b1957bec64a6ccb72e3ab95565be312": "0.12.0",
        "cd47fd156b872b3e90d97a3ce2fd2798707872e4d618559013b845ef86651250": "0.11.0",
        "06d9b7d7f69d02bfc2c990e0022a7b1246ce9dcd89d114992cf3c38ff0e6def2": "0.10.0",
        "2cb29cc438988eba464e5864a6eef179924d7f656261e423d0060eea3c1b81fd": "0.9.0",
    ]
}
