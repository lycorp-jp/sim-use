// SPDX-License-Identifier: Apache-2.0
@testable import iOSDeviceBackend
import DeviceInputProtocol
import Foundation
import SimUseCore
import Testing

@Suite("HID keys on a physical device")
struct PhysicalKeyboardTests {
    private func events(_ action: HIDKeyAction) throws -> [[DeviceKeyboard.Event]] {
        try PhysicalKeyboard.parts(action).map(\.events)
    }

    @Test("a key is held for its duration, and a combination releases its modifiers in reverse")
    func recipes() throws {
        #expect(try events(.key(40, duration: nil)) == [[.down(40), .delay(50), .up(40)]])
        #expect(try events(.key(42, duration: 4.999)) == [[.down(42), .delay(4999), .up(42)]])
        #expect(try events(.combo(modifiers: [227, 225], key: 4)) == [[
            .down(227), .down(225), .delay(100), .down(4), .delay(50), .up(4), .delay(50), .up(225), .up(227),
        ]])
        #expect(try events(.sequence([4, 4], delay: 0.1)) == [[
            .down(4), .delay(20), .up(4), .delay(100), .down(4), .delay(20), .up(4),
        ]])
    }

    /// The limits of idb: 256 events, and less than 5 s in all.
    @Test("a sequence is divided so that each part is accepted", arguments: [(0, 2), (0.1, 3), (1, 20), (5, 100)])
    func division(delay: Double, count: Int) throws {
        let keys = (0..<100).map { 4 + $0 % 26 }
        let parts = try events(.sequence(keys, delay: delay))
        #expect(parts.count == count)
        #expect(parts.joined().compactMap { if case .down(let key) = $0 { Int(key) } else { nil } } == keys)
        for part in parts {
            #expect(part.count <= 256)
            #expect(part.reduce(0) { if case .delay(let time) = $1 { $0 + time } else { $0 } } < 5000)
        }
    }

    @Test("what the device does not take is refused before the first key", arguments: [
        (HIDKeyAction.key(4, duration: 5), "shorter than 5 seconds"),
        (.key(4, duration: 4.9999), "shorter than 5 seconds"),
        (.key(4, duration: 1e20), "shorter than 5 seconds"),
        (.key(3, duration: nil), "HID 3"),
        (.sequence([4, 255], delay: 0.1), "HID 255 at position 2"),
        (.sequence([4], delay: 5.1), "5 seconds"),
        (.sequence(Array(repeating: 4, count: 101), delay: 0), "100 keys"),
        (.combo(modifiers: [4], key: 5), "224-231"),
        (.combo(modifiers: [224, 224], key: 5), "224-231"),
        (.combo(modifiers: [224], key: 224), "224-231"),
    ])
    func refusals(action: HIDKeyAction, text: String) async throws {
        var sent = 0
        do {
            _ = try await PhysicalKeyboard.send(action) { _ in sent += 1; return nil }
            Issue.record("not refused")
        } catch let error as TargetCapabilityError {
            #expect(error.reason.contains(text), "\(error.reason)")
            #expect(error.hint != nil)
        }
        #expect(sent == 0)
    }

    @Test("a failure after the first part says how many keys were sent, and the rest is not sent")
    func partial() async throws {
        struct Refused: Error {}
        var sent = 0
        do {
            _ = try await PhysicalKeyboard.send(.sequence(Array(repeating: 4, count: 100), delay: 0)) { _ in
                sent += 1
                if sent == 2 { throw Refused() }
                return nil
            }
            Issue.record("no error")
        } catch let error as CodedFailure {
            #expect(error.code == "outcome_unknown")
            #expect(error.errorDescription?.contains("64 of 100 keys") == true)
        }
        #expect(sent == 2)
        await #expect(throws: Refused.self) {
            _ = try await PhysicalKeyboard.send(.key(4, duration: nil)) { _ in throw Refused() }
        }
    }
}
