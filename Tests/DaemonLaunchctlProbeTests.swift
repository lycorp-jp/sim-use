// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore
import Testing
@testable import iOSSimBackend

struct DaemonLaunchctlProbeTests {
    @Test func onlyRunningHostedAppsEnterTheSnapshot() async {
        let result = await BundleIdentifierResolver.probe {
            """
            PID Status Label
            10 0 UIKitApplication:com.example.one[abc]
            - 0 UIKitApplication:com.example.stopped[def]
            20 0 com.apple.SpringBoard
            30 0 UIKitApplication:com.example.two[ghi]
            """
        }
        #expect(result?.appsByPid == [10: "com.example.one", 30: "com.example.two"])
    }

    @Test func aListWithoutHostedAppsIsStillAReading() async {
        let result = await BundleIdentifierResolver.probe { "PID Status Label\n20 0 com.apple.SpringBoard\n" }
        #expect(result == AppSnapshot(appsByPid: [:]))
    }

    @Test func missingOutputIsNotAnEmptyDevice() async {
        let missing = await BundleIdentifierResolver.probe { "" }
        let failed = await BundleIdentifierResolver.probe { throw CocoaError(.fileReadUnknown) }
        let timedOut = await BundleIdentifierResolver.probe(timeoutMs: 5) {
            try await Task.sleep(for: .seconds(5))
            return "PID Status Label\n10 0 UIKitApplication:com.example.one[abc]\n"
        }
        #expect(missing == nil)
        #expect(failed == nil)
        #expect(timedOut == nil)
    }
}
