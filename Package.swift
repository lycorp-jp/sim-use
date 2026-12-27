// swift-tools-version:5.10
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

#if os(macOS)
import Foundation

// CI caches the static library directory and PrivateHeaders. They contain build inputs,
// not runtime dependencies. Resolve paths from the package, not SwiftPM's cwd.
let archivesDir = "\(Context.packageDirectory)/build_products/XCFrameworks"
let inputs = try String(contentsOfFile: "\(Context.packageDirectory)/patches/idb/inputs.txt", encoding: .utf8)
    .split(whereSeparator: \.isNewline).map { line -> (policy: String, name: String) in
        let fields = line.split(whereSeparator: \.isWhitespace)
        precondition(fields.count == 2, "Invalid idb input: \(line)")
        return (String(fields[0]), String(fields[1]))
    }
let privateModules = inputs.filter { $0.policy == "headers" || $0.policy == "weak-link" }
let privateHeadersDir = "\(Context.packageDirectory)/build_products/PrivateHeaders"

// The bare -I is needed too: the private headers include their siblings
// framework-style (e.g. <CoreSimulator/NSObject-Protocol.h>), which
// resolves as a subdirectory of the PrivateHeaders root.
let privateModuleMapFlags: [String] = ["-I", archivesDir, "-Xcc", "-I\(privateHeadersDir)"] + privateModules.flatMap {
    ["-Xcc", "-fmodule-map-file=\(privateHeadersDir)/\($0.name)/module.modulemap"]
}

// The only Objective-C archive exposes a referenced exception guard. There
// are no category-only members, so no library needs -force_load.
// SwiftPM caches the manifest independently of inputs.txt. Let ld read
// the archive names from the same cache as the Swift modules at link time.
let fbLinkerFlags: [String] = [
    "-Xlinker", "-filelist", "-Xlinker", "\(archivesDir)/libraries.txt,\(archivesDir)",
] + privateModules.filter { $0.policy == "weak-link" }.flatMap {
    ["-Xlinker", "-weak_library", "-Xlinker", "\(privateHeadersDir)/\($0.name)/\($0.name).tbd"]
}

// CoreDevice stays out of sim-use: its load alone doubles the start time.
let helperLinkerFlags: [String] = inputs.filter { $0.policy == "helper-weak-link" }.flatMap {
    ["-Xlinker", "-weak_library", "-Xlinker", "\(privateHeadersDir)/\($0.name)/\($0.name).tbd"]
}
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
        .executable(
            name: "sim-use-device-input",
            targets: ["DeviceInput"]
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
                "IOSAccessibility",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/iOSSimBackend",
            swiftSettings: [
                .unsafeFlags(privateModuleMapFlags)
            ],
            plugins: ["VersionPlugin"]
        ),
        // What iOS tells about an element, for both iOS backends.
        .target(
            name: "IOSAccessibility",
            path: "Sources/IOSAccessibility",
            swiftSettings: [.unsafeFlags(privateModuleMapFlags)]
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
                "IOSAccessibility",
                "DeviceInputProtocol",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/iOSDeviceBackend",
            swiftSettings: [.unsafeFlags(privateModuleMapFlags)]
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
        .target(
            name: "DeviceInputProtocol",
            path: "Sources/DeviceInputProtocol",
            plugins: ["VersionPlugin"]
        ),
        // Input for physical devices, as a program of its own. See the header
        // of main.swift. Do not add it as a dependency of another target.
        .executableTarget(
            name: "DeviceInput",
            dependencies: ["DeviceInputProtocol", "SimUseCore"],
            path: "Sources/DeviceInput",
            swiftSettings: [.unsafeFlags(privateModuleMapFlags)],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-dead_strip",
                    "-Xlinker", "-headerpad_max_install_names",
                ] + fbLinkerFlags + helperLinkerFlags)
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
                "DeviceInputProtocol",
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
            dependencies: ["SimUse", "iOSSimBackend", "iOSDeviceBackend", "SimUseCore", "SimUseVideo", "DeviceInputProtocol", "IOSAccessibility"],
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
    ]
)
#endif
