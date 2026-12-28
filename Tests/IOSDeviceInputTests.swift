// SPDX-License-Identifier: Apache-2.0
@testable import iOSDeviceBackend
import DeviceInputProtocol
import Foundation
import SimUseCore
import Testing

@Suite("Start of the device input helper")
struct IOSDeviceInputTests {
    private static let request = DeviceInputRequest(udid: "u", input: .home)

    /// Runs `send` with a shell script in place of the helper.
    private func send(
        _ script: String, timeout: Duration = .seconds(20), home: URL = FileManager.default.temporaryDirectory
    ) async throws -> CommandAdvisory? {
        let helper = FileManager.default.temporaryDirectory.appendingPathComponent("device-input-\(UUID().uuidString)")
        try Data("#!/bin/bash\n\(script)\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        defer { try? FileManager.default.removeItem(at: helper) }
        return try await IOSDeviceInput.send(Self.request, helper: helper, timeout: timeout, home: home)
    }

    private func failure(_ script: String, timeout: Duration = .seconds(20)) async -> IOSDeviceInputError? {
        do {
            _ = try await send(script, timeout: timeout)
            return nil
        } catch {
            return error as? IOSDeviceInputError
        }
    }

    @Test("the helper gets the shared version and the request")
    func arguments() async throws {
        let received = FileManager.default.temporaryDirectory.appendingPathComponent("device-request-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: received) }
        let advisory = try await send("""
        [[ "$1" == '\(DeviceInputProtocol.version)' && "$2" == send && "$3" == - && $# == 3 ]] || exit 9
        cat > '\(received.path)'
        echo '{"ok":true,"version":"\(DeviceInputProtocol.version)","osVersion":"26.7.4"}'
        """)
        #expect(try JSONDecoder().decode(DeviceInputRequest.self, from: Data(contentsOf: received)) == Self.request)
        #expect(advisory == nil)
    }

    @Test("a version of iOS that was not measured gives an advisory", arguments: ["18.6", "28.0"])
    func unverified(version: String) async throws {
        let advisory = try await send(#"echo '{"ok":true,"version":"\#(DeviceInputProtocol.version)","osVersion":"\#(version)"}'"#)
        #expect(advisory?.kind == .unverifiedOSVersion)
        #expect(advisory?.message.contains(version) == true)
    }

    @Test("many inputs to one process of the input service give an advisory, until it starts again")
    func wornService() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("device-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        func reply(_ pid: Int, version: String = "26.7.4") -> String {
            #"echo '{"ok":true,"version":"\#(DeviceInputProtocol.version)","osVersion":"\#(version)","inputServicePID":\#(pid)}'"#
        }
        for _ in 1..<(InputServiceUse.advisoryCount - 1) { _ = try InputServiceUse.record(pid: 7, isNewHelper: true, udid: "u", home: home) }
        #expect(try await send(reply(7), home: home) == nil)

        let advisory = try #require(try await send(reply(7), home: home))
        #expect(advisory.kind == .inputServiceWorn)
        #expect(advisory.message.contains("--pid 7 --device u"))
        // Both reasons are told, and another device has its own count.
        let both = try #require(try await send(reply(7, version: "28.0"), home: home))
        #expect(both.message.contains("--pid 7") && both.message.contains("28.0"))
        #expect(try InputServiceUse.record(pid: 7, isNewHelper: true, udid: "v", home: home).count == 1)

        #expect(try await send(reply(8), home: home) == nil)
        #expect(try InputServiceUse.record(pid: 8, isNewHelper: true, udid: "u", home: home).count == 2)
    }

    @Test("a count that cannot be stored does not fail the command")
    func unstoredCount() async throws {
        let reply = #"echo '{"ok":true,"version":"\#(DeviceInputProtocol.version)","osVersion":"26.7.4","inputServicePID":7}'"#
        #expect(try await send(reply, home: URL(fileURLWithPath: "/dev/null")) == nil)
    }

    @Test("a refusal keeps its code, text and hint in the JSON error", arguments: [
        "device_locked", "device_not_wired", "stale_orientation", "point_off_screen", "outcome_unknown",
    ])
    func refusal(code: String) async throws {
        let error = try #require(await failure(
            #"echo '{"ok":false,"version":"x","failure":{"code":"\#(code)","message":"M","hint":"H"}}'; exit 1"#))
        let json = String(decoding: try JSONEnvelopeWriter.encodeError(error), as: UTF8.self)
        #expect(json == #"{"code":"\#(code)","error":"M","hint":"H","ok":false}"#)
    }

    @Test("only an uncertain orientation needs the size of the app, and nothing is sent without it")
    func confirmation() async throws {
        let tap = DeviceInputRequest(udid: "u", input: .tap(DevicePoint(x: 1, y: 2), hold: nil))
        let size = DeviceSize(width: 834, height: 1194)
        /// Returns the requests to the helper, and the code of the error.
        func run(_ first: DeviceInputFailure.Code?, appSize: @escaping () throws -> DeviceSize) async -> ([DeviceInputRequest], String?) {
            var sent: [DeviceInputRequest] = []
            do {
                _ = try await IOSDeviceInput.confirmed(tap, appSize: { try appSize() }, send: {
                    sent.append($0)
                    if let first, sent.count == 1 { throw IOSDeviceInputError(DeviceInputFailure(first, "M")) }
                    return nil
                })
                return (sent, nil)
            } catch {
                // `scroll` and `type` know only from this type that nothing was sent.
                return (sent, (error as? IOSDeviceInputError)?.code ?? "\(type(of: error))")
            }
        }
        func noRead() throws -> DeviceSize { Issue.record("The app was read."); throw CancellationError() }
        #expect(await run(nil, appSize: noRead) == ([tap], nil))
        #expect(await run(.outcomeUnknown, appSize: noRead) == ([tap], "outcome_unknown"))
        #expect(await run(.orientationUnconfirmed) { size } == ([tap, DeviceInputRequest(udid: "u", input: tap.input, frontAppSize: size)], nil))
        func readError(_ code: String) -> DeviceReadError { DeviceReadError(code: code, errorDescription: "M", hint: "H") }
        // The app gives no size, and the next try does not change that.
        let noSize: [Error] = [readError("device_read_failed"), readError("nothing_to_read"), DeviceScreenReader.Unavailable(reason: "R")]
        for error in noSize {
            #expect(await run(.orientationUnconfirmed) { throw error } == ([tap], "stale_orientation"))
        }
        // These need another repair than a turn.
        let others: [(Error, String)] = [
            (readError("device_locked"), "device_locked"), (readError("device_not_wired"), "device_not_wired"),
            (DeviceScreenReader.Unavailable(reason: "R", isFault: true), "device_unreadable"),
            (DeviceScreenReader.Unavailable(reason: "R", isFault: true, isServiceStuck: true), "device_service_stuck"),
            (CancellationError(), "CancellationError"),
        ]
        for (error, code) in others {
            #expect(await run(.orientationUnconfirmed) { throw error } == ([tap], code))
        }
    }

    @Test("a mixed installation tells how to repair it")
    func mismatch() async throws {
        let error = try #require(await failure(
            #"echo '{"ok":false,"version":"x","failure":{"code":"version_mismatch","message":"A, but B"}}'; exit 78"#))
        #expect(error.errorDescription == "A, but B")
        #expect(error.hint?.contains("reinstall") == true)
    }

    @Test("the end of the helper is seen each time")
    func manyInputs() async throws {
        actor Count {
            private(set) var value = 0
            func add() { value += 1 }
        }
        let count = Count(), all = 200
        // One helper for all: macOS checks each new executable, which takes 0.2 s.
        let helper = FileManager.default.temporaryDirectory.appendingPathComponent("device-input-\(UUID().uuidString)")
        try Data("#!/bin/bash\nexit 1\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        defer { try? FileManager.default.removeItem(at: helper) }
        // A wait that never ends cannot be cancelled, so it must not be a child of this test.
        Task {
            for _ in 0..<all {
                _ = try? await IOSDeviceInput.send(Self.request, helper: helper)
                await count.add()
            }
        }
        // The limit is a number of turns without a new end, not a time. On a busy
        // machine these turns wait in the same queue as the inputs, so they get slower too.
        var seen = 0, idleTurns = 0
        while seen < all, idleTurns < 300 {
            try await Task.sleep(for: .milliseconds(20))
            let value = await count.value
            idleTurns = value == seen ? idleTurns + 1 : 0
            seen = value
        }
        #expect(seen == all)
    }

    @Test("a missing helper tells how to repair it")
    func missing() async throws {
        await #expect { _ = try await IOSDeviceInput.send(Self.request, helper: URL(fileURLWithPath: "/nonexistent/helper")) } throws: {
            let error = $0 as? IOSDeviceInputError
            return error?.code == "helper_missing" && error?.hint?.contains("reinstall") == true
        }
    }

    @Test("a helper that does not confirm the input leaves the result unknown", arguments: [
        ("kill -ABRT $$", "signal 6"), ("exit 3", "exit code 3"), ("echo garbage", "exit code 0"),
        // A helper from before `send` existed.
        (#"echo '{"code":"usage","message":"M","ok":false,"version":"\#(DeviceInputProtocol.version)"}'; exit 64"#, "exit code 64"),
        (#"echo '{"ok":true,"version":"\#(DeviceInputProtocol.version)","osVersion":"26.7.4"}'; exit 1"#, "exit code 1"),
        (#"echo '{"ok":true,"version":"\#(DeviceInputProtocol.version)","osVersion":"26.7.4"}'; kill -TERM $$"#, "signal 15"),
        (#"echo '{"ok":true,"version":"other","osVersion":"26.7.4"}'"#, "exit code 0"),
        (#"echo '{"ok":true,"version":"\#(DeviceInputProtocol.version)"}'"#, "exit code 0"),
    ])
    func noAnswer(script: String, ending: String) async throws {
        let error = try #require(await failure(script))
        #expect(error.code == "outcome_unknown")
        #expect(error.errorDescription?.contains(ending) == true)
    }

    @Test("a helper that hangs is stopped")
    func hang() async throws {
        let error = try #require(await failure("exec sleep 30", timeout: .milliseconds(300)))
        #expect(error.code == "outcome_unknown")
        #expect(error.errorDescription?.contains("signal 15") == true)
    }
}
