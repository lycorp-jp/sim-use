// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import SimUse

struct SkillUpdateTests {
    @Test func onlyExplicitCodexInstallsReceiveUpdates() throws {
        let f = try Fixture()
        let target = f.root.appendingPathComponent(".codex/skills/sim-use")
        let file = target.appendingPathComponent("SKILL.md")
        try f.write("old", at: target)
        let digest = try SkillTree(target).digest
        try f.install()
        try f.write("new", at: f.source)
        try f.update("1.0.0", legacy: [digest: "0.9.0"])
        #expect(try f.text() == "new")
        #expect(try String(contentsOf: file, encoding: .utf8) == "old")
        try f.updater("1.0.0").install(at: target, custom: false, force: true)
        try f.write("next", at: f.source)
        try f.update("1.1.0")
        #expect(try String(contentsOf: file, encoding: .utf8) == "next")
        try f.write("mine", at: target)
        try f.update("1.2.0")
        #expect(try String(contentsOf: file, encoding: .utf8) == "mine")
        #expect(f.hints.contains { $0.contains("--client codex --force") })
    }

    @Test func upgradeAndNeverDowngrade() throws {
        let f = try Fixture()
        try f.install()
        try f.write("new", at: f.source)
        try f.update("0.10.0")
        #expect(try f.text() == "new")
        try f.write("older", at: f.source)
        try f.update("0.9.1")
        try f.update(nil)
        #expect(try f.text() == "new")
    }

    @Test func adoptOnlyKnownTrees() throws {
        let f = try Fixture()
        try f.write("old", at: f.target)
        let digest = try SkillTree(f.target).digest
        try f.write("new", at: f.source)
        try f.update("1.0.0", legacy: [digest: "0.9.0"])
        #expect(try f.text() == "new")
        try f.write("next", at: f.source)
        try f.update("1.1.0")
        #expect(try f.text() == "next")
    }

    @Test func unknownLegacyCopyGetsOneInteractiveHint() throws {
        let f = try Fixture()
        try f.write("mine", at: f.target)
        try f.update("1.0.0", interactive: false)
        #expect(f.hints.isEmpty)
        try f.update("1.0.0")
        try f.update("1.0.0")
        #expect(f.hints.count == 1)
        #expect(try f.text() == "mine")
    }

    @Test func customAndEditedCopiesStayPut() throws {
        for custom in [true, false] {
            let f = try Fixture()
            try f.install(custom: custom)
            if !custom { try f.write("mine", at: f.target) }
            try f.write("upgrade", at: f.source)
            try f.update("1.0.0")
            try f.update("1.0.0")
            #expect(try f.text() == (custom ? "old" : "mine"))
            #expect(f.hints.count == 1)
        }
    }

    @Test func linkedHomeIsResolvedBeforeCheckingClients() throws {
        let f = try Fixture()
        let alias = f.root.appendingPathComponent("linked-home")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: f.root)
        func updater(_ version: String) -> SkillUpdater {
            f.updater(version, home: alias)
        }
        try updater("0.9.0").install(at: alias.appendingPathComponent(".claude/skills/sim-use"),
                                    custom: false, force: false)
        try f.write("new", at: f.source)
        updater("1.0.0").check(interactive: true) { Issue.record("\($0)") }
        #expect(try f.text() == "new")
    }

    @Test(arguments: [".claude", ".claude/skills", ".claude/skills/sim-use"])
    func linksBelowHomeStayManual(component: String) throws {
        let f = try Fixture()
        try f.write("old", at: f.target)
        let digest = try SkillTree(f.target).digest
        let link = f.root.appendingPathComponent(component)
        let repo = f.root.appendingPathComponent("repo")
        try FileManager.default.moveItem(at: link, to: repo)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo)
        try f.write("new", at: f.source)
        for _ in 0..<2 { try f.update("1.0.0", legacy: [digest: "0.9.0"]) }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == repo.path)
        #expect(try f.text() == "old")
        #expect(f.hints.count == 1)
        #expect(f.hints.first?.contains("--force") == false)
    }

    @Test func pythonCachesDoNotBlockOrTravelWithAnUpgrade() throws {
        let f = try Fixture()
        let cache = "scripts/__pycache__/example.cpython-314.pyc"
        try f.file(cache, in: f.source)
        try f.file("scripts/example.py", in: f.source)
        try f.install()
        #expect(!FileManager.default.fileExists(atPath: f.target.appendingPathComponent(cache).path))
        try f.file(cache, in: f.target)
        try FileManager.default.removeItem(at: f.source.appendingPathComponent("scripts/example.py"))
        try f.write("new", at: f.source)
        try f.update("1.0.0")
        #expect(try f.text() == "new")
        #expect(!FileManager.default.fileExists(atPath: f.target.appendingPathComponent("scripts").path))
    }

    @Test func extraFilesAndMissingFilesBlockReplacement() throws {
        for extra in [true, false] {
            let f = try Fixture()
            try f.file("old.md", in: f.source)
            try f.install()
            if extra { try f.file("extra.md", in: f.target) }
            else { try FileManager.default.removeItem(at: f.target.appendingPathComponent("old.md")) }
            try f.write("new", at: f.source)
            try f.update("1.0.0")
            #expect(try f.text() == "old")
            #expect(f.hints.count == 1)
        }
    }

    @Test func removedCopiesAreForgotten() throws {
        for explicit in [true, false] {
            let f = try Fixture()
            try f.install()
            let updater = f.updater("1.0.0")
            if explicit { try updater.uninstall(at: f.target) }
            else { try FileManager.default.removeItem(at: f.target) }
            try f.update("1.0.0")
            #expect(!FileManager.default.fileExists(atPath: f.target.path))
            #expect(try SkillRegistry.read(from: updater.stateDirectory).entries.isEmpty)
        }
    }

    @Test func lockContentionAndCorruptConfigAreSilent() throws {
        let f = try Fixture()
        try f.install()
        let config = f.updater("1.0.0").stateDirectory
        try f.write("new", at: f.source)
        try SkillRegistry.modify(in: config, wait: true) { _ in
            try f.update("1.0.0")
            #expect(try f.text() == "old")
        }
        let file = config.appendingPathComponent("skills.json")
        try "bad".write(to: file, atomically: true, encoding: .utf8)
        try f.update("1.0.0")
        #expect(try String(contentsOf: file, encoding: .utf8) == "bad")
        #expect(try f.text() == "old")
        #expect(f.hints.isEmpty)
    }

    @Test(arguments: [true, false])
    func recoverInterruptedExchange(swapped: Bool) throws {
        let f = try Fixture()
        try f.install()
        let u = f.updater("1.0.0")
        try f.write("new", at: f.source)
        let tree = try SkillTree(f.source)
        try SkillRegistry.modify(in: u.stateDirectory, wait: true) { state in
            let key = try #require(state.entries.keys.first)
            state.entries[key]?.pending = .init(version: "1.0.0", digest: tree.digest)
            if swapped { try tree.install(at: URL(fileURLWithPath: key), replacing: true) }
        }
        try f.update("1.0.0")
        let state = try SkillRegistry.read(from: u.stateDirectory)
        #expect(state.entries.values.first?.installed?.version == "1.0.0")
        #expect(state.entries.values.first?.pending == nil)
        #expect(try f.text() == "new")
    }

    @Test func bothClientsAndDevelopmentVersions() throws {
        let f = try Fixture()
        let other = f.root.appendingPathComponent(".agents/skills/sim-use")
        try f.install()
        try f.updater("0.9.0").install(at: other, custom: false, force: false)
        try f.write("new", at: f.source)
        try f.update("1.0.0-rc.1")
        try f.update(nil)
        #expect(try f.text() == "old")
        try f.write("mine", at: other)
        try f.update("1.0.0")
        #expect(try f.text() == "new")
        #expect(try String(contentsOf: other.appendingPathComponent("SKILL.md"), encoding: .utf8) == "mine")
        #expect(f.hints.first?.contains("--client agents --force") == true)
    }

    @Test func projectAliasDoesNotBecomeAManagedClient() throws {
        let f = try Fixture()
        let directory = f.target.deletingLastPathComponent()
        let link = f.root.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)
        let alias = link.appendingPathComponent("sim-use")
        try f.updater("0.9.0").install(at: alias, custom: true, force: false)
        let digest = try SkillTree(f.target).digest
        try f.write("new", at: f.source)
        try f.update("1.0.0", legacy: [digest: "0.9.0"])
        #expect(try f.text() == "old")
        #expect(f.hints.count == 1)
        let u = f.updater("1.0.0")
        try u.uninstall(at: alias, custom: true)
        #expect(try SkillRegistry.read(from: u.stateDirectory).entries.isEmpty)
    }

    @Test func explicitInitSurvivesAnUnavailableRegistry() throws {
        let f = try Fixture()
        try f.file(".sim-use", in: f.root)
        try f.install()
        try f.write("new", at: f.source)
        try f.update("1.0.0")
        #expect(try f.text() == "old")
        #expect(f.hints.isEmpty)
        try f.updater("1.0.0").uninstall(at: f.target)
        #expect(!FileManager.default.fileExists(atPath: f.target.path))
    }

    @Test func developmentInstallCannotBeAdoptedByMatchingContents() throws {
        let f = try Fixture()
        try f.updater(nil).install(at: f.target, custom: false, force: false)
        let digest = try SkillTree(f.target).digest
        try f.write("new", at: f.source)
        try f.update("1.0.0", legacy: [digest: "0.9.0"])
        #expect(try f.text() == "old")
    }

    @Test func incompleteReleaseLeavesOldCopyAndReceiptUntilRepair() throws {
        let f = try Fixture()
        let reference = "references/pitfalls.md"
        try f.file(reference, in: f.source)
        try f.install()
        try f.write("new", at: f.source)
        let u = f.updater("1.0.0")
        try FileManager.default.removeItem(at: f.source.appendingPathComponent(reference))
        u.check(interactive: true) { Issue.record("\($0)") }
        let state = try SkillRegistry.read(from: u.stateDirectory)
        #expect(state.entries.values.first?.installed?.version == "0.9.0")
        #expect(state.entries.values.first?.pending == nil)
        #expect(try f.text() == "old")
        #expect(FileManager.default.fileExists(atPath: f.target.appendingPathComponent(reference).path))
        #expect(throws: CocoaError.self) { try u.install(at: f.target, custom: false, force: true) }
        try f.file(reference, in: f.source)
        u.check(interactive: true) { Issue.record("\($0)") }
        #expect(try f.text() == "new")
        #expect(try SkillRegistry.read(from: u.stateDirectory).entries.values.first?.installed?.version == "1.0.0")
    }

    @Test(arguments: [".sim-use", ".sim-use/skills.json", ".sim-use/skills.lock"])
    func linkedStateStaysUntouched(path: String) throws {
        let f = try Fixture()
        let repo = f.root.appendingPathComponent("repo")
        let link = f.root.appendingPathComponent(path)
        let manager = FileManager.default
        try manager.createDirectory(at: repo, withIntermediateDirectories: true)
        try manager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        let destination = path == ".sim-use" ? repo : repo.appendingPathComponent(link.lastPathComponent)
        try manager.createSymbolicLink(at: link, withDestinationURL: destination)
        try f.install()
        try f.write("new", at: f.source)
        try f.update("1.0.0", legacy: [SkillTree(f.target).digest: "0.9.0"])
        #expect(try f.text() == "old")
        #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == destination.path)
        #expect(try manager.contentsOfDirectory(atPath: repo.path).isEmpty)
    }

    @Test func linkedDotfilesAreIndependentOfMachineState() throws {
        let f = try Fixture()
        let repo = f.root.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: f.root.appendingPathComponent(".config"), withDestinationURL: repo)
        try f.install()
        try f.write("new", at: f.source)
        try f.update("1.0.0")
        #expect(try f.text() == "new")
        #expect(try FileManager.default.contentsOfDirectory(atPath: repo.path).isEmpty)
        #expect(FileManager.default.fileExists(atPath: f.root.appendingPathComponent(".sim-use/skills.json").path))
    }

    private final class Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        var target: URL { root.appendingPathComponent(".claude/skills/sim-use") }
        var source: URL { root.appendingPathComponent("bundle") }
        var hints: [String] = []

        init() throws { try write("old", at: source) }
        deinit { try? FileManager.default.removeItem(at: root) }
        func write(_ text: String, at directory: URL) throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try text.write(to: directory.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        }
        func file(_ path: String, in directory: URL) throws {
            let url = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        func text() throws -> String {
            try String(contentsOf: target.appendingPathComponent("SKILL.md"), encoding: .utf8)
        }
        func updater(_ version: String?, legacy: [String: String] = [:], home: URL? = nil) -> SkillUpdater {
            let release = version.map {
                SkillRegistry.Receipt(version: $0, digest: (try? SkillTree(source).digest) ?? "")
            }
            return SkillUpdater(home: home ?? root, release: release, source: source, legacy: legacy)
        }
        func install(custom: Bool = false) throws {
            try updater("0.9.0").install(at: target, custom: custom, force: false)
        }
        func update(_ version: String?, legacy: [String: String] = [:], interactive: Bool = true) throws {
            updater(version, legacy: legacy).check(interactive: interactive) { hints.append($0) }
        }
    }
}
