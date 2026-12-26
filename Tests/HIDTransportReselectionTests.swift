// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import FBSimulatorControl
@testable import iOSSimBackend
import SimUseCore
import Testing

@Suite("HID transport negotiation and delivery")
struct HIDTransportReselectionTests {
    @Test("automatic selection belongs to the handshake, not a process snapshot")
    func automatic() throws {
        #expect(try HIDInteractor.requestedTransport(nil, version: "1155.4") == nil)
        #expect(try HIDInteractor.requestedTransport(nil, version: "999.1") == nil)
    }

    @Test("only explicit debug overrides force the transport")
    func overrides() throws {
        #expect(try HIDInteractor.requestedTransport("Indigo", version: "1155.4") == .indigo)
        #expect(try HIDInteractor.requestedTransport("DTUHID", version: "1155.4") == .dtuhid)
        #expect(throws: CLIError.self) { try HIDInteractor.requestedTransport("other", version: "1155.4") }
    }

    @Test("an unknown CoreSimulator version cannot default to Indigo", arguments: [nil, "", "unknown", ".3", "123..4"] as [String?])
    func unknownVersion(_ version: String?) {
        #expect(throws: CLIError.self) { try HIDInteractor.requestedTransport(nil, version: version) }
    }

    @Test("a routed touch never goes down the main digitizer by mistake")
    func wrongDigitizer() {
        #expect(throws: CLIError.self) {
            try HIDInteractor.checkTouchTransport(.indigo, requiresDTUHID: true)
        }
        #expect(throws: Never.self) { try HIDInteractor.checkTouchTransport(.dtuhid, requiresDTUHID: true) }
        #expect(throws: Never.self) { try HIDInteractor.checkTouchTransport(.indigo, requiresDTUHID: false) }
    }

    // The Indigo transport reaches only the main display of a
    // single-display simulator. On an iPhone Duo its touch input is lost
    // on the cover too, which is the main display, while its button input
    // arrives (docs/ai/010-display-routing/007-duo-cover-indigo-touch.md).
    @Test("touch input needs DTUHID off the main display and on any multi-display simulator")
    func touchRequiresDTUHID() {
        let route = TouchRoute(digitizerTarget: 3, screenSize: CGSize(width: 2007, height: 2853), screenScale: 3)
        #expect(HIDInteractor.touchRequiresDTUHID(route: route, multiDisplay: false))
        #expect(HIDInteractor.touchRequiresDTUHID(route: route, multiDisplay: true))
        #expect(HIDInteractor.touchRequiresDTUHID(route: nil, multiDisplay: true))
        #expect(!HIDInteractor.touchRequiresDTUHID(route: nil, multiDisplay: false))
    }
}
