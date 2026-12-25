// swift-tools-version:5.10
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

#if os(macOS)
import Foundation

// The FB* XCFrameworks built by `scripts/build.sh` are STATIC archives
// (upstream idb switched its frameworks to MACH_O_TYPE staticlib), so the
// FB* code links into the consuming binary and nothing is loaded at
// runtime. Two consequences wired up below:
//
// 1. The FB* Swift modules import the reverse-engineered private-framework
//    Clang modules bundled with idb (CoreSimulator, SimulatorKit, ...).
//    Every target that compiles `import FBControlCore` /
//    `import FBSimulatorControl` — directly or through iOSSimBackend's
//    swiftmodule — needs those module maps on the compiler search path.
//    `scripts/build.sh` stages them under build_products/PrivateHeaders/.
// 2. The static archives defer their CoreSimulator /
//    AccessibilityPlatformTranslation class references to the final link,
//    which must weak-link the .tbd stubs (the real frameworks are loaded
//    at runtime by FBSimulatorControlFrameworkLoader).
//
// The ObjC-heavy archives are `-force_load`ed (per archive, NOT a blanket
// `-ObjC`): their category-only members (e.g. FBControlCoreLogger+OSLog)
// export no referenced symbol, so a normal archive link drops them and
// the first runtime use dies with "unrecognized selector"
// (+[FBControlCoreLoggerFactory osLoggerWithLevel:], reproduced).
// CompanionUtilities is deliberately NOT force-loaded: it is pure Swift
// (everything it provides is pulled in by ordinary symbol references),
// and force-loading it makes Xcode 26.5-built binaries abort with
// "freed pointer was not the last allocation" — a Swift task-allocator
// trap in unrelated async code (bisected per-archive; Xcode 27 B4 builds
// don't trip it).
//
// Both flag sets use `Context.packageDirectory` because SwiftPM resolves
// relative compiler/linker arguments against an unspecified working
// directory that differs between the classic and SwiftBuild backends.
// unsafeFlags make this package unusable as a SwiftPM dependency of
// another package; sim-use is a root package (CLI tool), so that is fine.

// Keep the inventory in the same cache key as the idb patches. Each row
// specifies a linkage policy and a module name, in scheme build order.
let inputs = try String(contentsOfFile: "\(Context.packageDirectory)/patches/idb/inputs.txt", encoding: .utf8)
    .split(whereSeparator: \.isNewline).map { line -> (policy: String, name: String) in
        let fields = line.split(whereSeparator: \.isWhitespace)
        precondition(fields.count == 2, "Invalid idb input: \(line)")
        return (String(fields[0]), String(fields[1]))
    }
let frameworks = inputs.filter { $0.policy == "framework" || $0.policy == "force-load" }
let privateModules = inputs.filter { $0.policy == "headers" || $0.policy == "weak-link" }
precondition(frameworks.count + privateModules.count == inputs.count, "Unknown idb linkage policy")
let privateHeadersDir = "\(Context.packageDirectory)/build_products/PrivateHeaders"

// The bare -I is needed too: the private headers include their siblings
// framework-style (e.g. <CoreSimulator/NSObject-Protocol.h>), which
// resolves as a subdirectory of the PrivateHeaders root.
let privateModuleMapFlags: [String] = ["-Xcc", "-I\(privateHeadersDir)"] + privateModules.flatMap {
    ["-Xcc", "-fmodule-map-file=\(privateHeadersDir)/\($0.name)/module.modulemap"]
}

let fbLinkerFlags: [String] = frameworks.filter { $0.policy == "force-load" }.flatMap { input in
    [
        "-Xlinker", "-force_load",
        "-Xlinker",
        "\(Context.packageDirectory)/build_products/XCFrameworks/\(input.name).xcframework/macos-arm64_x86_64/\(input.name).framework/Versions/A/\(input.name)",
    ]
} + privateModules.filter { $0.policy == "weak-link" }.flatMap {
    ["-Xlinker", "-weak_library", "-Xlinker", "\(privateHeadersDir)/\($0.name)/\($0.name).tbd"]
} + [
    // The stub of idb does not list the classes that TranslatorClient uses.
    "-Xlinker", "-weak_library", "-Xlinker", "\(Context.packageDirectory)/LinkerStubs/AccessibilityPlatformTranslation.tbd",
]
#endif

#if os(Linux)
// Linux builds the Android half only. The Android backend drives the
// device through `adb` plus the bridge APK's HTTP server and needs none
// of the Apple frameworks below: no iOS backends, no FB* XCFrameworks,
// and no SimUseVideo (AVFoundation), so `record-video` / `stream-video`
// are left out. `sim-use` is built from `SimUseLinux`, which exposes the
// Android verbs at the top level plus the `android` namespace.
let package = Package(
    name: "SimUse",
    products: [
        .executable(
            name: "sim-use",
            targets: ["SimUseLinux"]
        ),
        .library(
            name: "SimUseCore",
            targets: ["SimUseCore"]
        ),
        .library(
            name: "AndroidBackend",
            targets: ["AndroidBackend"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        .target(
            name: "SimUseCore",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/SimUseCore",
            plugins: ["VersionPlugin"]
        ),
        .target(
            name: "AndroidBackend",
            dependencies: [
                "SimUseCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/AndroidBackend",
            // Host-side video capture: the two verbs and the streaming
            // process only they use.
            exclude: [
                "Adb/AdbStreamingProcess.swift",
                "Verbs/AndroidRecordVideoCommand.swift",
                "Verbs/AndroidStreamVideoCommand.swift",
            ],
            resources: [
                .copy("Resources"),
            ]
        ),
        .executableTarget(
            name: "SimUseLinux",
            dependencies: [
                "SimUseCore",
                "AndroidBackend",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/SimUseLinux",
            plugins: ["VersionPlugin"]
        ),
        .testTarget(
            name: "SimUseCoreTests",
            dependencies: ["SimUseCore"],
            path: "Tests/SimUseCoreTests"
        ),
        .testTarget(
            name: "AndroidBackendTests",
            dependencies: ["AndroidBackend", "SimUseCore"],
            path: "Tests/AndroidBackendTests",
            exclude: [
                "AndroidRecordVideoArgumentTests.swift",
            ]
        ),
        .plugin(
            name: "VersionPlugin",
            capability: .buildTool(),
            path: "Plugins/VersionPlugin"
        ),
    ]
)
#else
let package = Package(
    name: "SimUse",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "sim-use",
            targets: ["SimUse"]
        ),
        .library(
            name: "SimUseCore",
            targets: ["SimUseCore"]
        ),
        .library(
            name: "SimUseVideo",
            targets: ["SimUseVideo"]
        ),
        .library(
            name: "AndroidBackend",
            targets: ["AndroidBackend"]
        ),
        .library(
            name: "iOSSimBackend",
            targets: ["iOSSimBackend"]
        ),
        .library(
            name: "iOSDeviceBackend",
            targets: ["iOSDeviceBackend"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        .target(
            name: "SimUseCore",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/SimUseCore",
            // VERSION is consumed by the daemon (DaemonClient version-
            // check gate, DaemonServer ping response). Generating it
            // per-target is cheap and keeps the daemon dependency-free
            // of higher targets.
            plugins: ["VersionPlugin"]
        ),
        // Platform-neutral host-side video plumbing (H.264 parsing/muxing/
        // encoding, frame utilities) shared by both backends. Must stay
        // FB*-free: anything that needs FBSimulatorControl belongs in
        // iOSSimBackend, anything adb-shaped in AndroidBackend.
        .target(
            name: "SimUseVideo",
            dependencies: [
                "SimUseCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/SimUseVideo"
        ),
        .target(
            name: "iOSSimBackend",
            dependencies: [
                "SimUseCore",
                "SimUseVideo",
                "FBSimulatorControl",
                "FBControlCore",
                "XCTestBootstrap",
                "CompanionUtilities",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/iOSSimBackend",
            swiftSettings: [
                .unsafeFlags(privateModuleMapFlags)
            ],
            plugins: ["VersionPlugin"]
        ),
        // Physical iOS devices, driven over the accessibility audit daemon
        // (usbmux lockdown -> DTX). sim-use installs no XCUITest runner and
        // needs no Developer Disk Image; the target app must already be
        // development-signed. With no element geometry, this target cannot
        // share iOSSimBackend's frame-based machinery.
        .target(
            name: "iOSDeviceBackend",
            dependencies: [
                "SimUseCore",
                "FBDeviceControl",
                "FBControlCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/iOSDeviceBackend"
        ),
        .target(
            name: "AndroidBackend",
            dependencies: [
                "SimUseCore",
                "SimUseVideo",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/AndroidBackend",
            // Resources/ holds `sim-use-device-bridge.apk` at runtime
            // (built by `scripts/build-bridge.sh`). Copy the whole
            // directory so the SPM build doesn't require the APK to
            // exist at build time — `AndroidDeviceController` surfaces
            // a clear "Bridge APK not found" error when the resource
            // is missing.
            resources: [
                .copy("Resources"),
            ]
        ),
        .executableTarget(
            name: "SimUse",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                "SimUseCore",
                "SimUseVideo",
                "AndroidBackend",
                "iOSSimBackend",
                "iOSDeviceBackend",
                "FBSimulatorControl",
                "FBControlCore",
                "XCTestBootstrap",
                "FBDeviceControl",
                "CompanionUtilities"
            ],
            path: "Sources/SimUse",
            resources: [
                .copy("Resources/skills"),
                // Built Viewer SPA assets (Vite output). Re-generated by
                // `scripts/build-viewer.sh`; committed so `swift build`
                // works without Node on contributor machines that don't
                // touch the Viewer. The `viewer` subcommand reads this
                // tree via `Bundle.module.resourceURL` and serves it
                // out of a local HTTP listener.
                .copy("Resources/viewer"),
            ],
            swiftSettings: [
                .unsafeFlags(["-parse-as-library"] + privateModuleMapFlags)
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-dead_strip",
                    "-Xlinker", "-headerpad_max_install_names",
                ] + fbLinkerFlags)
            ],
            plugins: ["VersionPlugin"]
        ),
        .testTarget(
            name: "SimUseTests",
            dependencies: ["SimUse", "iOSSimBackend", "iOSDeviceBackend", "SimUseCore", "SimUseVideo"],
            path: "Tests",
            // `Tests/` is the umbrella path; the sub-target test
            // directories below sit under it as separate testTargets.
            // List them by name in `exclude` so SwiftPM doesn't double-
            // claim their sources. Add new test sub-directories here
            // when adding new testTargets, or move them out from under
            // `Tests/` to drop this maintenance burden.
            exclude: [
                "SimUseCoreTests",
                "AndroidBackendTests",
            ],
            resources: [
                .copy("README.md"),
                .copy("Fixtures")
            ],
            swiftSettings: [
                .unsafeFlags(privateModuleMapFlags)
            ],
            linkerSettings: [
                .unsafeFlags(fbLinkerFlags)
            ]
        ),
        .testTarget(
            name: "SimUseCoreTests",
            dependencies: ["SimUseCore"],
            path: "Tests/SimUseCoreTests"
        ),
        .testTarget(
            name: "AndroidBackendTests",
            dependencies: ["AndroidBackend", "SimUseCore"],
            path: "Tests/AndroidBackendTests"
            // `Fixtures/` here is empty (`.gitkeep` only) — listing
            // it as a resource would emit a SwiftPM warning. Add a
            // `.copy("Fixtures")` entry when real fixture files
            // land.
        ),
        .plugin(
            name: "VersionPlugin",
            capability: .buildTool(),
            path: "Plugins/VersionPlugin"
        ),
    ] + frameworks.map {
        .binaryTarget(name: $0.name, path: "build_products/XCFrameworks/\($0.name).xcframework")
    }
)
#endif
