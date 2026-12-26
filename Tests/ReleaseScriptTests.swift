// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

// One at a time: each input check starts about 100 processes, and all of them
// together can take a small CI machine past the 30 s limit of CommandRunner.
@Suite("Release Script Tests", .serialized)
struct ReleaseScriptTests {
    @Test("notarized formulas preserve the upstream signature")
    func notarizedFormula() async throws {
        let result = try await generateFormula(notarized: true)
        #expect(result.exitCode == 0, "\(result.output)")
        #expect(!result.output.contains("def post_install"))
        #expect(!result.output.contains("codesign"))
        #expect(result.output.contains("SimUse_AndroidBackend.bundle"))
        #expect(!result.output.contains("\"Frameworks\""))
        #expect(result.output.contains("libexec.install \"sim-use-device-input\" if Hardware::CPU.arm?"))
    }

    @Test("legacy formulas retain ad-hoc signing")
    func legacyFormula() async throws {
        let result = try await generateFormula(notarized: false)
        #expect(result.exitCode == 0, "\(result.output)")
        #expect(result.output.contains("def post_install"))
        #expect(result.output.contains("\"--sign\", \"-\""))
        #expect(result.output.contains("libexec/\"sim-use-device-input\" if Hardware::CPU.arm?"))
    }

    @Test("the release driver selects signing and skill maintenance independently", arguments: [
        (notarized: true, options: "--skip-build --gh-release", enabled: false),
        (notarized: true, options: "--gh-release", enabled: true),
        (notarized: false, options: "--gh-release", enabled: true),
        (notarized: false, options: "--gh-release --gh-release-prerelease", enabled: false),
        (notarized: false, options: "--gh-release --release-owner fork", enabled: false),
        (notarized: false, options: "", enabled: false),
    ])
    func releaseDriver(testCase: (notarized: Bool, options: String, enabled: Bool)) async throws {
        let notarized = testCase.notarized
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try copyScript("local-release.sh", to: root)
        try copyScript("stamp-skill.py", to: root)
        try write("skill", to: "skills/sim-use/SKILL.md", in: root)
        for directory in ["build_products/XCFrameworks", "build_products/PrivateHeaders"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        try write("versionName = \"0.16.0\"\n", to: "bridge/app/build.gradle.kts", in: root)
        try write("apk", to: "Sources/AndroidBackend/Resources/sim-use-device-bridge.apk", in: root)
        try write("viewer", to: "Sources/SimUse/Resources/viewer/index.html", in: root)
        try write("#!/bin/bash\nexit 0\n", to: "build_products/sim-use", in: root, executable: true)
        try write("#!/bin/bash\nexit 0\n", to: "scripts/check-protocol-parity.sh", in: root, executable: true)
        try write("#!/bin/bash\nexit 99\n", to: "bin/gh", in: root, executable: true)
        try write(#"""
        #!/bin/bash
        [[ "$1" == sync-skills ]] || exit 88
        touch "$FIXTURE_ROOT/synced"
        """#, to: "bin/make", in: root, executable: true)
        try write(#"""
        #!/bin/bash
        if [[ "$1" == executable ]]; then
            [[ -f "$FIXTURE_ROOT/synced" ]] || exit 88
            printf '%s' "$SIM_USE_SKILL_RELEASE" > "$FIXTURE_ROOT/marker"
        fi
        """#, to: "scripts/build.sh", in: root, executable: true)
        try write("#!/bin/bash\nprintf 'status: Accepted\\n'\n", to: "bin/xcrun", in: root, executable: true)
        try write(#"""
        #!/bin/bash
        set -euo pipefail
        operation="$1"; shift
        stage=""; archive=""
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --stage-dir) stage="$2"; shift 2 ;;
                --archive) archive="$2"; shift 2 ;;
                *) shift ;;
            esac
        done
        case "$operation" in
            stage-build-output)
                skills="$stage/SimUse_SimUse.bundle/Contents/Resources/skills"
                mkdir -p "$skills/sim-use"
                printf skill > "$skills/sim-use/SKILL.md"
                printf stale > "$skills/release.json"
                printf binary > "$stage/sim-use" ;;
            create-*) printf archive > "$archive" ;;
        esac
        """#, to: "scripts/release-artifacts.sh", in: root, executable: true)
        try write(#"""
        #!/bin/bash
        printf '%s\n' "$@" > "$FIXTURE_ROOT/generator-args"
        exit 73
        """#, to: "scripts/generate-homebrew-formula.sh", in: root, executable: true)

        let mode = notarized ? " --notarize --codesign-identity fixture" : ""
        let result = try await CommandRunner.run(
            "bash \(quote(root.appendingPathComponent("scripts/local-release.sh").path)) --version 0.16.0 \(testCase.options) --skip-bridge --skip-viewer\(mode)",
            environment: fixtureEnvironment(root), allowFailure: true
        )
        #expect(result.exitCode == 73, "driver did not reach the generator: \(result.output)")
        let stamp = root.appendingPathComponent("dist/stage/SimUse_SimUse.bundle/Contents/Resources/skills/release.json")
        #expect(FileManager.default.fileExists(atPath: stamp.path) == testCase.enabled)
        if testCase.enabled {
            let receipt = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: stamp))
            #expect(receipt["version"] == "0.16.0")
            #expect(receipt["digest"] == "48d3bd6cf8e8fc36cda73e493c571ace5c6a633f2a91a6dc0cb6b92bd7b356e6")
        }
        let marker = try? String(contentsOf: root.appendingPathComponent("marker"), encoding: .utf8)
        let expected = testCase.options.contains("--skip-build") ? nil : (testCase.enabled ? "1" : "0")
        #expect(marker == expected)
        let arguments = try String(contentsOf: root.appendingPathComponent("generator-args"), encoding: .utf8)
        #expect(arguments.split(separator: "\n").contains("--notarized") == notarized)
    }

    @Test("a partial staged skill cannot receive a release stamp")
    func missingReferenceStopsRelease() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("skill", to: "source/SKILL.md", in: root)
        try write("guide", to: "source/references/guide.md", in: root)
        try write("skill", to: "stage/sim-use/SKILL.md", in: root)
        let result = try await CommandRunner.run(
            "python3 scripts/stamp-skill.py 0.16.0 \(quote(root.path))/source \(quote(root.path))/stage",
            allowFailure: true
        )
        #expect(result.exitCode != 0)
        #expect(result.output.contains("differs from the release source"))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("stage/release.json").path))
    }

    struct InstallCase: CustomTestStringConvertible {
        var notarized = true
        var mutated: String?
        var assessment = "skip"
        var arch = "arm64"
        var helper = "same build"
        var error: String?
        var testDescription: String {
            "\(arch), notarized: \(notarized), changed: \(mutated ?? "none"), assessment: \(assessment), helper: \(helper)"
        }
    }

    @Test("install verification preserves the selected signing mode", arguments: [
        InstallCase(),
        InstallCase(notarized: false),
        InstallCase(mutated: "sim-use", error: "Installed binary differs from the notarized archive"),
        InstallCase(mutated: "sim-use-device-input", error: "Installed binary differs from the notarized archive"),
        InstallCase(assessment: "valid-cli"),
        InstallCase(assessment: "accepted"),
        InstallCase(assessment: "rejected", error: "no ad-hoc fallback was attempted"),
        // Intel: the formula leaves the helper out, and the rest must still pass.
        InstallCase(arch: "x86_64", helper: "missing"),
        InstallCase(notarized: false, arch: "x86_64", helper: "missing"),
        InstallCase(arch: "x86_64", error: "must not be installed on Intel"),
        InstallCase(helper: "missing", error: "Installed binary is missing"),
        InstallCase(helper: "accepts any version", error: "accepted a different sim-use version"),
    ])
    func installVerification(_ testCase: InstallCase) async throws {
        let notarized = testCase.notarized
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try copyScript("verify-brew-install.sh", to: root)
        try copyScript("generate-homebrew-formula.sh", to: root)
        try write("#!/bin/bash\nprintf '0.16.0\\n'\n", to: "payload/sim-use", in: root, executable: true)
        let check = testCase.helper == "accepts any version" ? "" : #"[[ "$1" == 0.16.0 ]]"#
        try write("#!/bin/bash\n\(check)\n", to: "payload/sim-use-device-input", in: root, executable: true)
        try write("#!/bin/bash\nprintf '\(testCase.arch)\\n'\n", to: "bin/uname", in: root, executable: true)
        let resourcePath = notarized ? "Contents/Resources/Resources" : "Resources"
        try write("apk fixture", to: "payload/SimUse_AndroidBackend.bundle/\(resourcePath)/sim-use-device-bridge.apk", in: root)
        try write("skill fixture", to: "payload/SimUse_SimUse.bundle/Contents/Resources/skills/sim-use/SKILL.md", in: root)
        let archive = root.appendingPathComponent("fixture.tar.gz")
        _ = try await CommandRunner.run("tar -czf \(quote(archive.path)) -C \(quote(root.appendingPathComponent("payload").path)) sim-use sim-use-device-input SimUse_SimUse.bundle SimUse_AndroidBackend.bundle")
        try write(#"""
        #!/bin/bash
        set -euo pipefail
        printf '%s\n' "$*" >> "$FIXTURE_ROOT/brew-args"
        case "$1" in
            --repository) printf '%s\n' "$FIXTURE_ROOT/brew" ;;
            --cellar) printf '%s\n' "$FIXTURE_ROOT/cellar" ;;
            list) exit 1 ;;
            install)
                cp "$FIXTURE_ROOT/brew/Library/Taps/sim-use-release-test/homebrew-dryrun/Formula/sim-use-dryrun.rb" "$FIXTURE_ROOT/installed-formula.rb"
                target="$FIXTURE_ROOT/cellar/sim-use-dryrun/0.16.0/libexec"
                mkdir -p "$target"
                tar -xzf "$FIXTURE_ROOT/fixture.tar.gz" -C "$target"
                if [[ -n "$MUTATE_INSTALL" ]]; then
                    printf '\n# changed\n' >> "$target/$MUTATE_INSTALL"
                fi
                if [[ "$HELPER" == "missing" ]]; then rm "$target/sim-use-device-input"; fi
                ;;
        esac
        """#, to: "bin/brew", in: root, executable: true)
        try write(#"""
        #!/bin/bash
        printf '%s\n' 'Authority=Developer ID Application: Fixture (GFPYJQXRSN)' 'TeamIdentifier=GFPYJQXRSN'
        """#, to: "bin/codesign", in: root, executable: true)
        try write(#"""
        #!/bin/bash
        case "$ASSESSMENT" in
            valid-cli) printf 'rejected (the code is valid but does not seem to be an app)\n' ;;
            accepted) printf 'accepted\n'; exit 0 ;;
            *) printf 'rejected\nsource=Unnotarized Developer ID\n' ;;
        esac
        exit 3
        """#, to: "bin/spctl", in: root, executable: true)
        var mode = notarized
            ? " --require-developer-id --download-url https://example.com/sim-use.tar.gz"
            : ""
        if testCase.assessment != "skip" { mode += " --require-spctl-accept" }
        var environment = fixtureEnvironment(root)
        environment["MUTATE_INSTALL"] = testCase.mutated ?? ""
        environment["HELPER"] = testCase.helper
        environment["ASSESSMENT"] = testCase.assessment
        let result = try await CommandRunner.run(
            "bash \(quote(root.appendingPathComponent("scripts/verify-brew-install.sh").path)) --archive \(quote(archive.path)) --version 0.16.0\(mode)",
            environment: environment, allowFailure: true
        )
        if let error = testCase.error {
            #expect(result.exitCode != 0)
            #expect(result.output.contains(error), "\(result.output)")
        } else {
            #expect(result.exitCode == 0, "\(result.output)")
        }
        let formula = try String(contentsOf: root.appendingPathComponent("installed-formula.rb"), encoding: .utf8)
        #expect(formula.contains("class SimUseDryrun < Formula"))
        #expect(formula.contains("bin.write_exec_script"))
        #expect(!formula.contains("\"Frameworks\""))
        #expect(formula.contains("def post_install") != notarized)
        #expect(formula.contains(notarized ? "https://example.com/sim-use.tar.gz" : "file://"))
        if !notarized { #expect(formula.contains("release%20fixture%20")) }
        let commands = try String(contentsOf: root.appendingPathComponent("brew-args"), encoding: .utf8)
        #expect(commands.contains("install --formula --skip-link"))
        #expect(!commands.contains("uninstall --force"))
        if testCase.error == nil {
            #expect(commands.contains("test --force"))
        }
    }

    @Test("verification refuses an existing workspace without deleting it")
    func existingWorkspaceIsPreserved() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try copyScript("verify-brew-install.sh", to: root)
        try write("fixture", to: "archive.tar.gz", in: root)
        let sentinel = "brew/Library/Taps/sim-use-release-test/homebrew-dryrun/keep"
        try write("existing work", to: sentinel, in: root)
        try write(#"""
        #!/bin/bash
        case "$1" in
            --repository) printf '%s\n' "$FIXTURE_ROOT/brew" ;;
            --cellar) printf '%s\n' "$FIXTURE_ROOT/cellar" ;;
            *) exit 99 ;;
        esac
        """#, to: "bin/brew", in: root, executable: true)
        let result = try await CommandRunner.run(
            "bash \(quote(root.appendingPathComponent("scripts/verify-brew-install.sh").path)) --archive \(quote(root.appendingPathComponent("archive.tar.gz").path)) --version 0.16.0",
            environment: fixtureEnvironment(root), allowFailure: true
        )
        #expect(result.exitCode != 0)
        #expect(result.output.contains("Verification tap already exists"))
        #expect(try String(contentsOf: root.appendingPathComponent(sentinel), encoding: .utf8) == "existing work")
    }

    private let coreArchive = "XCFrameworks/libFBControlCore.a"

    @Test("the stage has both executables, with their own architectures", arguments: [
        (defect: "none", error: nil as String?),
        // The path of the stage contains both names, so it cannot supply a missing slice.
        (defect: "sim-use without x86_64", error: "Missing architecture 'x86_64'"),
        (defect: "no helper", error: "missing executable sim-use-device-input"),
        (defect: "helper without arm64", error: "Missing architecture 'arm64'"),
        (defect: "sim-use links CoreDevice", error: "sim-use links CoreDevice"),
    ])
    func stagedExecutables(_ testCase: (defect: String, error: String?)) async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let stage = root.appendingPathComponent("arm64 x86_64")
        try write("viewer", to: "SimUse_SimUse.bundle/viewer/index.html", in: stage)
        try write("asset", to: "SimUse_SimUse.bundle/viewer/assets/main.js", in: stage)
        try write("PK" + String(repeating: "0", count: 100_000),
                  to: "SimUse_AndroidBackend.bundle/Resources/sim-use-device-bridge.apk", in: stage)
        try write("int main(void) { return 0; }", to: "main.c", in: root)
        try write("""
        --- !tapi-tbd
        tbd-version: 4
        targets: [ arm64-macos ]
        install-name: '/Library/Developer/PrivateFrameworks/CoreDevice.framework/Versions/A/CoreDevice'
        exports:
          - targets: [ arm64-macos ]
            symbols: [ _fixture ]
        ...

        """, to: "CoreDevice.tbd", in: root)
        let mainFlags = switch testCase.defect {
        case "sim-use without x86_64": "-arch arm64"
        case "sim-use links CoreDevice": "-arch arm64 -arch x86_64 -Xarch_arm64 -Wl,-needed_library,CoreDevice.tbd"
        default: "-arch arm64 -arch x86_64"
        }
        let helper = testCase.defect == "no helper" ? "" : """
        clang \(testCase.defect == "helper without arm64" ? "-arch x86_64" : "-arch arm64") main.c -o \(quote(stage.path))/sim-use-device-input
        """
        _ = try await CommandRunner.run("""
        set -e
        cd \(quote(root.path))
        clang \(mainFlags) main.c -o \(quote(stage.path))/sim-use
        \(helper)
        """)
        let result = try await CommandRunner.run(
            "scripts/release-artifacts.sh verify-stage --stage-dir \(quote(stage.path))", allowFailure: true
        )
        #expect(result.exitCode == (testCase.error == nil ? 0 : 1), "\(result.output)")
        if let error = testCase.error { #expect(result.output.contains(error), "\(result.output)") }
    }

    // Mirror idb_build_identity with a fixture revision. A cache from before
    // build stamps were introduced is still a valid source of test binaries.
    private func fixtureStamp() async throws -> String {
        try await CommandRunner.run("""
        set -eo pipefail
        shopt -s nullglob
        xcodebuild -version
        echo fixture
        cat patches/idb/inputs.txt patches/idb/*.patch | shasum -a 256
        """).output
    }

    private func copyIDBInputs(to root: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["XCFrameworks", "PrivateHeaders"] {
            // copyItem copies a symlink as a symlink. Never corrupt a shared cache.
            let source = URL(fileURLWithPath: "build_products/\(name)").resolvingSymlinksInPath()
            try fm.copyItem(at: source, to: root.appendingPathComponent(name))
        }
        let stamp = try await fixtureStamp()
        try write(stamp, to: "XCFrameworks/idb-build.txt", in: root)
    }

    @Test("verify the inputs SwiftPM consumes, including both module slices", arguments: [
        "archive", "libraries.txt", "deployment target", "x86_64-apple-macos.swiftmodule", "module.modulemap", "FBObjCExceptionGuard.h", "CoreSimulator.tbd", "CoreDevice.tbd", "stamp"
    ])
    func incompleteInputs(_ missing: String) async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try await copyIDBInputs(to: root)
        let target: URL
        var expected = missing
        switch missing {
        case "libraries.txt":
            target = root.appendingPathComponent("XCFrameworks/libraries.txt")
        case "stamp":
            target = root.appendingPathComponent("XCFrameworks/idb-build.txt")
            expected = "do not match"
        case "archive", "deployment target":
            target = root.appendingPathComponent(coreArchive)
            expected = missing == "archive" ? "Missing architecture 'x86_64'" : "macOS 14.0"
        case "module.modulemap", "FBObjCExceptionGuard.h":
            target = root.appendingPathComponent("XCFrameworks/FBControlCoreObjC/\(missing)")
        case "CoreSimulator.tbd", "CoreDevice.tbd":
            target = root.appendingPathComponent("PrivateHeaders/\(missing.dropLast(4))/\(missing)")
        default:
            target = root.appendingPathComponent("XCFrameworks/FBControlCore.swiftmodule/\(missing)")
        }
        let parent = target.deletingLastPathComponent().resolvingSymlinksInPath().path
        try #require(parent.hasPrefix(root.resolvingSymlinksInPath().path + "/"))
        try fm.removeItem(at: target)
        if missing == "stamp" {
            try "Xcode 0.0".write(to: target, atomically: true, encoding: .utf8)
        } else if missing == "libraries.txt" {
            try "libFBControlCore.a\n".write(to: target, atomically: true, encoding: .utf8)
        } else if missing == "deployment target" {
            // Both slices exist, but one member needs a newer system.
            _ = try await CommandRunner.run("""
            set -e
            cd \(quote(root.path))
            echo 'int fixture;' > input.c
            clang -target arm64-apple-macos14 -c input.c -o arm.o
            clang -target x86_64-apple-macos15 -c input.c -o intel.o
            libtool -static arm.o intel.o -o \(quote(target.path))
            """)
        } else if missing == "archive" {
            _ = try await CommandRunner.run("lipo build_products/\(coreArchive) -thin arm64 -output \(quote(target.path))")
        }
        let result = try await CommandRunner.run(
            "scripts/build.sh verify-xcframeworks", environment: ["BUILD_OUTPUT_DIR": root.path, "IDB_GIT_REF": "fixture"], allowFailure: true
        )
        #expect(result.exitCode != 0)
        #expect(result.output.contains(expected), "\(result.output)")
    }

    @Test("install checks both sources and invalidates the previous XCFramework cache", arguments: [true, false])
    func splitInstall(staleProject: Bool) async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let stamp = try await fixtureStamp()
        try write(stamp, to: "derived/idb-build.txt", in: root)
        try write(staleProject ? "other checkout" : stamp,
                  to: "checkout/FBSimulatorControl.xcodeproj/idb-build.txt", in: root)
        let oldStamp = "out/XCFrameworks/idb-build.txt"
        try write("previous build", to: oldStamp, in: root)
        let header = "PrivateHeaders/CoreSimulator/module.modulemap"
        try write("previous header", to: "out/\(header)", in: root)
        for line in try String(contentsOfFile: "patches/idb/inputs.txt", encoding: .utf8).split(separator: "\n") {
            let fields = line.split(separator: " ")
            let products = "derived/Build/Products/Release"
            if fields[0] == "objc" {
                try write("archive", to: "\(products)/lib\(fields[1]).a", in: root)
                try write("header", to: "checkout/\(fields[1])/include/module.modulemap", in: root)
            } else if fields[0] == "scheme" || fields[0] == "library" {
                try write("archive", to: "\(products)/lib\(fields[1]).a", in: root)
                try write("module", to: "\(products)/\(fields[1]).swiftmodule/test", in: root)
            } else if fields[0] == "helper-weak-link" {
                try write("stub", to: "checkout/PrivateHeaders/\(fields[1])/\(fields[1]).tbd", in: root)
            } else {
                try write("new header", to: "checkout/PrivateHeaders/\(fields[1])/module.modulemap", in: root)
            }
        }
        let result = try await CommandRunner.run("scripts/build.sh install", environment: [
            "IDB_GIT_REF": "fixture",
            "IDB_CHECKOUT_DIR": root.appendingPathComponent("checkout").path,
            "DERIVED_DATA_PATH": root.appendingPathComponent("derived").path,
            "BUILD_OUTPUT_DIR": root.appendingPathComponent("out").path,
        ], allowFailure: true)
        #expect(result.exitCode == (staleProject ? 1 : 0), "\(result.output)")
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(oldStamp).path) == staleProject)
        let content = try String(contentsOf: root.appendingPathComponent("out/\(header)"), encoding: .utf8)
        #expect(content == (staleProject ? "previous header" : "new header"))
    }

    @Test("executable verifies the package inputs, not the output directory", arguments: [true, false])
    func executableInputs(validPackage: Bool) async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try copyScript("build.sh", to: root)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("patches"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "patches/idb"), to: root.appendingPathComponent("patches/idb"))
        try write("#!/bin/bash\nexit 97\n", to: "bin/swift", in: root, executable: true)
        var environment = fixtureEnvironment(root)
        try write("fixture", to: "Package.swift", in: root)
        let cache = root.appendingPathComponent("cache")
        try await copyIDBInputs(to: cache)
        environment["IDB_GIT_REF"] = "fixture"
        if validPackage {
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("build_products"), withDestinationURL: cache)
        }
        environment["BUILD_OUTPUT_DIR"] = validPackage ? root.path : cache.path
        let result = try await CommandRunner.run(
            "cd \(quote(root.path)) && scripts/build.sh executable", environment: environment, allowFailure: true
        )
        // Only a valid package should reach the Swift stub.
        #expect(result.exitCode == (validPackage ? 97 : 1), "\(result.output)")
        if !validPackage { #expect(result.output.contains("Missing idb input:"), "\(result.output)") }
    }

    private func generateFormula(notarized: Bool) async throws -> (output: String, exitCode: Int32) {
        let mode = notarized ? " --notarized" : ""
        return try await CommandRunner.run(
            "bash scripts/generate-homebrew-formula.sh --formula-class SimUse --homepage https://example.com --version 0.16.0 --url https://example.com/sim-use.tar.gz --sha256 fixture\(mode)",
            allowFailure: true
        )
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("release fixture \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tmp"), withIntermediateDirectories: true)
        return root
    }

    private func copyScript(_ name: String, to root: URL) throws {
        try write(String(contentsOfFile: "scripts/\(name)", encoding: .utf8), to: "scripts/\(name)", in: root, executable: true)
    }

    private func write(_ content: String, to path: String, in root: URL, executable: Bool = false) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }

    private func fixtureEnvironment(_ root: URL) -> [String: String] {
        [
            "FIXTURE_ROOT": root.path,
            "PATH": root.appendingPathComponent("bin").path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
            "TMPDIR": root.appendingPathComponent("tmp").path,
        ]
    }

    private func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
