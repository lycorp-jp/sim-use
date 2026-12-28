// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore
import Testing
@testable import AndroidBackend

@Suite struct AndroidKeyguardTests {
    @Test func cannotConfirmAbsenceUntilUnlock() async throws {
        let root = ElementNode(
            resourceId: "", package: "app", className: "android.widget.FrameLayout", text: "", contentDescription: "",
            boundsInScreen: .init(left: 0, top: 0, right: 400, bottom: 800), children: [])
        let request = WaitRequest(selector: WaitSelector(label: "Send"), absent: true, stable: false,
                                  quiet: 0.1, timeout: 1, pollInterval: 0.5)
        func wait(unlock: Bool) async throws -> WaitResult {
            var time = 0.0
            return try await AndroidWaitCommand.wait(request, now: { time }, sleep: { time += $0 }) {
                .init(root: root, raw: Data(), display: nil, options: .default, keyguard: !unlock || time == 0)
            }
        }
        let result = try await wait(unlock: true)
        #expect(result.reads == 2)
        do {
            _ = try await wait(unlock: false)
            Issue.record("The lock screen cannot prove absence")
        } catch {
            #expect(error.localizedDescription.contains("lock screen"))
            #expect(!error.localizedDescription.contains("web page"))
        }
    }
}
