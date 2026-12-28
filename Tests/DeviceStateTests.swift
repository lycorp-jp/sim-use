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
        ("rot0", "portrait", false, 430, 932), ("rot90", "landscapeRight", false, 932, 430),
    ])
    func size(display: String, device: String, isPad: Bool, width: Double, height: Double) throws {
        let state = try DeviceState(
            details: details(type: isPad ? "iPad" : "iPhone"),
            displays: displays(display, device: device, isPad: isPad), lockState: lock())
        #expect(state.screen?.width == width)
        #expect(state.screen?.height == height)
        #expect(state.screen?.trust == .certain)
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
        #expect(try refusal(display, device: device, app: nil)?.code == .staleOrientation)
        // With the rotation lock, the display does not follow the device.
        #expect(try refusal(display, device: device, app: nil, locked: true) == nil)
    }

    @Test("an iPhone that is held upside down takes the input, because its apps stay upright")
    func upsideDownPhone() throws {
        #expect(try refusal("rot0", device: "portraitUpsideDown", app: nil, isPad: false) == nil)
    }

    private static let portrait = DeviceSize(width: 834, height: 1194), landscape = DeviceSize(width: 1194, height: 834)

    private func refusal(
        _ display: String, device: String, app: DeviceSize?, locked: Bool = false, isPad: Bool = true
    ) throws -> DeviceInputFailure? {
        try DeviceState(
            details: details(type: isPad ? "iPad" : "iPhone"),
            displays: displays(display, device: device, locked: locked, isPad: isPad), lockState: lock()
        ).refusal(of: DeviceInputRequest(udid: "u", input: .tap(DevicePoint(x: 10, y: 20), hold: nil), frontAppSize: app))
    }

    @Test("an app that does not turn with the device takes the input, after a look at its size", arguments: [
        ("rot90", "landscapeLeft", true), ("rot90", "landscapeRight", true), ("rot0", "landscapeLeft", false),
        // Not one of the four names: the device gives nothing to compare with.
        ("rot90", "unknown", true),
    ])
    func quarterTurn(display: String, device: String, isPad: Bool) throws {
        let app = isPad ? Self.portrait : DeviceSize(width: 430, height: 932)
        #expect(try refusal(display, device: device, app: nil, isPad: isPad)?.code == .orientationUnconfirmed)
        #expect(try refusal(display, device: device, app: app, isPad: isPad) == nil)
        #expect(try refusal(display, device: device, app: app, locked: true, isPad: isPad) == nil)
        // A zoomed display gives the app another number of points.
        #expect(try refusal(display, device: device, app: DeviceSize(width: app.width * 1.2, height: app.height * 1.2), isPad: isPad) == nil)
    }

    @Test("a display that is a quarter of a turn behind the device is refused")
    func quarterTurnBehind() throws {
        let failure = try #require(try refusal("rot180", device: "portraitUpsideDown", app: Self.portrait))
        #expect(failure.code == .staleOrientation)
        #expect(failure.message.contains("1194 x 834 points, but the app in front has 834 x 1194"))
        #expect(failure.hint?.contains("orientation set faceUp") == true)
        // An app in half of the screen does not tell how the screen is turned.
        #expect(try refusal("rot180", device: "portraitUpsideDown", app: DeviceSize(width: 834, height: 597))?.code == .staleOrientation)
        #expect(try refusal("rot180", device: "portraitUpsideDown", app: DeviceSize(width: 0, height: 0))?.code == .staleOrientation)
    }

    @Test("an input without a point does not need the orientation", arguments: ["portraitUpsideDown", "landscapeLeft", "unknown"])
    func noPoint(device: String) throws {
        let state = try DeviceState(details: details(), displays: displays("rot90", device: device), lockState: lock())
        for input in [DeviceInputRequest.Input.home, .keyboard(.paste)] {
            #expect(state.refusal(of: DeviceInputRequest(udid: "u", input: input)) == nil)
        }
    }

    /// The table in docs/ai/067-device-input-helper/005-stale-orientation.md
    @Test("no old orientation of an iPad display is used, for each turn of the device")
    func everyTurn() throws {
        let turns = [
            ("portrait", "rot90", Self.portrait), ("landscapeLeft", "rot0", Self.landscape),
            ("portraitUpsideDown", "rot270", Self.portrait), ("landscapeRight", "rot180", Self.landscape),
        ]
        for (device, right, app) in turns {
            for (_, display, _) in turns {
                let failure = try refusal(display, device: device, app: app)
                #expect(failure?.code == (display == right ? nil : .staleOrientation), "\(device), \(display)")
            }
        }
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
