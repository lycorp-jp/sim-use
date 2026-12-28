// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

// Device-free checks of the table in scripts/e2e-changed.sh: `--print
// --files` only plans, so these pin which suites a changed path selects.
#if os(macOS)
@Suite("E2E Changed Plan Tests")
struct E2EChangedPlanTests {
    @Test("a changed path selects the suites that cover it", arguments: [
        (
            files: "Sources/SimUse/Commands/Key.swift",
            ios: "BatchTests KeyComboTests KeySequenceTests KeyTests",
            android: "AndroidKeyTests"
        ),
        (
            files: "Sources/iOSSimBackend/Verbs/IOSSimTapCommand.swift",
            ios: "BatchTests TapTests UICoordinateDefaultTests",
            android: "nothing to run"
        ),
        (
            files: "Sources/SimUse/Commands/Paste.swift",
            ios: "BatchTests PasteTests",
            android: "AndroidTypeTests"
        ),
        (
            files: "Sources/AndroidBackend/Verbs/AndroidGestureCommand.swift",
            ios: "nothing to run",
            android: "AndroidMultiTouchTests AndroidSwipeScrollTests"
        ),
        (
            files: "Sources/SimUse/Commands/RecordVideo.swift",
            ios: "BatchTests RecordVideoTests RoutedVideoTests StreamVideoDebugTest StreamVideoTests",
            android: "AndroidRecordVideoTests"
        ),
        (
            files: "Sources/SimUseCore/Outline.swift",
            ios: "DescribeUITests GestureTests/scroll TapTests TypeTests",
            android: "AndroidDescribeUITests AndroidSwipeScrollTests AndroidTapTests AndroidTypeTests"
        ),
        (
            files: "Sources/SimUseCore/IOSOutline/OutlineFormatter.swift",
            ios: "DescribeUITests GestureTests/scroll SideBarOutlineTests TapTests TypeTests",
            android: "nothing to run"
        ),
        (
            files: "Sources/SimUse/Commands/LongPress.swift",
            ios: "BatchTests TouchTests",
            android: "AndroidTapTests"
        ),
        (
            files: "Sources/SimUseCore/DeepRead.swift",
            ios: "DeepReadTests",
            android: "nothing to run"
        ),
        (
            files: "Sources/SimUse/Commands/Scroll.swift",
            ios: "GestureTests/scroll",
            android: "AndroidSwipeScrollTests"
        ),
        (
            files: "Sources/SimUseCore/ScrollEngine.swift",
            ios: "GestureTests/scroll",
            android: "AndroidSwipeScrollTests"
        ),
        (
            files: "Sources/SimUseCore/WaitEngine.swift",
            ios: "WaitTests",
            android: "AndroidWaitTests"
        ),
        (
            files: "Sources/SimUse/Commands/Wait.swift",
            ios: "BatchTests WaitTests",
            android: "AndroidWaitTests"
        ),
        (
            files: "Sources/iOSSimBackend/HID/HIDInteractor.swift",
            ios: "full run",
            android: "nothing to run"
        ),
        (
            files: "Tests/TestUtilities.swift",
            ios: "full run",
            android: "AndroidDescribeUITests AndroidSwipeScrollTests AndroidTapTests AndroidTypeTests"
        ),
        (
            files: "bridge/app/build.gradle.kts",
            ios: "nothing to run",
            android: "full run"
        ),
        (
            files: "README.md docs/ai/README.md Tests/OutlineFormatterTests.swift Playgrounds/iOS/SimUsePlayground/Baseline/SmallIconsScene.swift",
            ios: "nothing to run",
            android: "nothing to run"
        ),
        (
            files: "Sources/SimUse/Commands/DeviceText.swift Tests/IOSDeviceTextE2ETests.swift Playgrounds/iOS/SimUsePlayground/Views/DeviceTextView.swift",
            ios: "nothing to run",
            android: "nothing to run"
        ),
        (
            files: "Sources/NewModule/Unknown.swift",
            ios: "full run",
            android: "full run"
        ),
    ])
    func plan(_ testCase: (files: String, ios: String, android: String)) throws {
        let output = try runPlan(files: testCase.files)
        #expect(output.contains("iOS:     \(testCase.ios)\n"), "\(output)")
        #expect(output.contains("Android: \(testCase.android)\n"), "\(output)")
    }

    @Test("a bridge change asks for the bridge APK to be rebuilt first")
    func bridgeChangeRebuildsTheBridge() throws {
        let notice = "(after scripts/build-bridge.sh"
        #expect(try runPlan(files: "bridge/app/build.gradle.kts").contains(notice))
        #expect(try runPlan(files: "scripts/build-bridge.sh").contains(notice))
        #expect(!(try runPlan(files: "bridge/README.md").contains(notice)))
        #expect(!(try runPlan(files: "Sources/AndroidBackend/Adb/Adb.swift").contains(notice)))
    }

    private func runPlan(files: String, testFile: String = #filePath) throws -> String {
        let root = URL(fileURLWithPath: testFile).deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["scripts/e2e-changed.sh", "--print", "--files", files]
        process.currentDirectoryURL = root
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self)
        #expect(process.terminationStatus == 0, "\(output)")
        return output
    }
}
#endif
