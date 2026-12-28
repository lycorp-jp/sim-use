// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import SimUseCore

@Suite struct KeyguardTests {
    @Test func inputSupersedesTargetLookupAndAReadSupersedesInput() {
        let state = CommandKeyguard()
        #expect(state.notice == nil)
        state.read(true)
        #expect(state.notice == .screen)
        state.input(false)
        #expect(state.notice == nil)
        state.input(true)
        #expect(state.notice == .beforeInput)
        #expect(state.notice?.line.contains("before") == true)
        state.read(false)
        #expect(state.notice == nil)
        state.read(true)
        #expect(state.notice == .screen)
    }

    @Test func survivesDaemonAndDoesNotChangeOrdinaryOutput() throws {
        var response = DaemonSuccessResponse(data: [1])
        response.keyguard = .beforeInput
        let payload = try JSONDecoder().decode(DaemonClientSuccessPayload<[Int]>.self, from: JSONEncoder().encode(response))
        #expect(payload.keyguard == .beforeInput)
        let json = try JSONEnvelopeWriter.encodeSuccess(payload.data, keyguard: payload.keyguard)
        let fields = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(fields["keyguard"] as? Bool == true)
        #expect(fields["keyguardAt"] as? String == "before_input")
        #expect(try String(decoding: JSONEnvelopeWriter.encodeSuccess([1]), as: UTF8.self) == #"{"data":[1],"ok":true}"#)
    }
}
