// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import Testing

@Suite("Refusal of input on a physical device")
struct DeviceStateTests {
    private static let request = DeviceInputRequest(udid: "u", input: .tap(DevicePoint(x: 10, y: 20), hold: nil))

    private func details(transport: String = "wired", address: String = "fd30::1", type: String = "iPad") -> Data {
        Data("""
        {"result":{"properties":{
          "connection":{"transportType":"\(transport)","tunnelIPAddressString":"\(address)"},
          "hardware":{"deviceType":"\(type)"},
          "software":{"osVersionNumber":{"stringValue":"26.7.4"}}}}}
        """.utf8)
    }

    /// Real values: the panel of an iPad has landscape bounds, that of an iPhone has portrait bounds.
    private func displays(_ display: String, device: String, locked: Bool = false, isPad: Bool = true) -> Data {
        let (bounds, scale) = isPad ? ("[2388,1668]", 2) : ("[1290,2796]", 3)
        return Data("""
        {"result":{
          "displays":[{"primary":true,"bounds":[[0,0],\(bounds)],"pointScale":\(scale),"currentOrientation":"\(display)"}],
          "orientation":{"currentDeviceNonFlatOrientation":"\(device)","currentDeviceOrientationLocked":\(locked)}}}
        """.utf8)
    }

    private func lock(_ isLocked: Bool = false) -> Data {
        Data(#"{"result":{"passcodeRequired":\#(isLocked),"unlockedSinceBoot":true}}"#.utf8)
    }

    @Test("an unlocked device on a cable takes the input")
    func accepted() throws {
        let state = try DeviceState(details: details(), displays: displays("rot90", device: "portrait"), lockState: lock())
        #expect(state.refusal(of: Self.request) == nil)
        #expect(state.osVersion == "26.7.4")
    }

    @Test("a locked device refuses each input, also Home")
    func locked() throws {
        let state = try DeviceState(details: details(), displays: nil, lockState: lock(true))
        for input in [DeviceInputRequest.Input.home, .keyboard(.paste), .keyboard(.type([.init(usage: 4, shift: false)]))] {
            #expect(state.refusal(of: DeviceInputRequest(udid: "u", input: input))?.code == .deviceLocked)
        }
    }

    @Test("a device without a cable is refused", arguments: ["localNetwork", "none"])
    func notWired(transport: String) throws {
        let state = try DeviceState(details: details(transport: transport), displays: nil, lockState: lock())
        #expect(state.refusal(of: Self.request)?.code == .notWired)
    }

    @Test("the screen has the size of the present orientation", arguments: [
        ("rot90", "portrait", true, 834.0, 1194.0), ("rot270", "portraitUpsideDown", true, 834, 1194),
        ("rot0", "landscapeLeft", true, 1194, 834), ("rot180", "landscapeRight", true, 1194, 834),
        ("rot0", "portrait", false, 430, 932), ("rot90", "landscapeLeft", false, 932, 430),
    ])
    func size(display: String, device: String, isPad: Bool, width: Double, height: Double) throws {
        let state = try DeviceState(
            details: details(type: isPad ? "iPad" : "iPhone"),
            displays: displays(display, device: device, isPad: isPad), lockState: lock())
        #expect(state.screen?.width == width)
        #expect(state.screen?.height == height)
        #expect(state.screen?.isStale == false)
        // The far corner is on the screen, and one point more is not.
        func code(_ x: Double, _ y: Double) -> DeviceInputFailure.Code? {
            state.refusal(of: DeviceInputRequest(
                udid: "u", input: .swipe(from: DevicePoint(x: 1, y: 1), to: DevicePoint(x: x, y: y), duration: 0.3, delta: 10)))?.code
        }
        #expect(code(width, height) == nil)
        #expect(code(width + 1, height) == .pointOffScreen)
        #expect(code(width, height + 1) == .pointOffScreen)
        #expect(code(-1, 0) == .pointOffScreen)
    }

    @Test("a refused point tells the size and how to convert a screenshot pixel")
    func offScreenText() throws {
        let state = try DeviceState(details: details(), displays: displays("rot90", device: "portrait"), lockState: lock())
        let refusal = try #require(state.refusal(of: DeviceInputRequest(udid: "u", input: .tap(DevicePoint(x: 1200.5, y: 20), hold: nil))))
        #expect(refusal.message.contains("(1200.5, 20)"))
        #expect(refusal.message.contains("834 x 1194 points"))
        #expect(refusal.hint?.contains("by 2.") == true)
    }

    @Test("an iPad display that is half a turn behind the device is refused", arguments: [
        ("rot90", "portraitUpsideDown"), ("rot270", "portrait"), ("rot0", "landscapeRight"), ("rot180", "landscapeLeft"),
    ])
    func stale(display: String, device: String) throws {
        func refusal(isPad: Bool = true, locked: Bool = false) throws -> DeviceInputFailure? {
            try DeviceState(
                details: details(type: isPad ? "iPad" : "iPhone"),
                displays: displays(display, device: device, locked: locked, isPad: isPad), lockState: lock()
            ).refusal(of: Self.request)
        }
        #expect(try refusal()?.code == .staleOrientation)
        // With the rotation lock, the display does not follow the device.
        #expect(try refusal(locked: true) == nil)
        // Not seen on an iPhone, where an app that stays upright is usual.
        #expect(try refusal(isPad: false) == nil)
    }

    @Test("an app that does not turn with the iPad takes the input", arguments: ["landscapeLeft", "landscapeRight"])
    func quarterTurn(device: String) throws {
        let state = try DeviceState(details: details(), displays: displays("rot90", device: device), lockState: lock())
        #expect(state.refusal(of: Self.request) == nil)
    }

    @Test("a change to Wi-Fi or a new tunnel is a different connection")
    func connection() throws {
        let before = try DeviceState.connection(details: details())
        #expect(try DeviceState.connection(details: details()) == before)
        #expect(try DeviceState.connection(details: details(transport: "localNetwork")) != before)
        #expect(try DeviceState.connection(details: details(address: "fd30::2")) != before)
    }

    @Test("the process that takes the input is found in the process list")
    func inputService() throws {
        func pid(_ items: String) throws -> Int? {
            try DeviceState.inputServicePID(processes: Data(#"{"result":{"runningProcesses":[\#(items)]}}"#.utf8))
        }
        let other = #"{"executable":"file:///sbin/launchd","processIdentifier":1},{"processIdentifier":2}"#
        #expect(try pid(other + #",{"executable":"file:///System/Developer/usr/libexec/dtuhidd","processIdentifier":4886}"#) == 4886)
        #expect(try pid(other) == nil)
    }

    @Test("an answer that cannot be read stops the input")
    func unreadable() {
        #expect { try DeviceState(details: Data("{}".utf8), displays: nil, lockState: lock()) } throws: {
            ($0 as? DeviceInputFailure)?.code == .deviceUnreadable
        }
    }
}
