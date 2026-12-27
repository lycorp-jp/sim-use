// SPDX-License-Identifier: Apache-2.0
@testable import iOSDeviceBackend
import DeviceInputProtocol
import Foundation
import SimUseCore
import Testing

/// sim-use against a program that behaves like `sim-use-device-input serve`.
/// Serialized: each test starts processes.
@Suite("Resident input helper: start, replace and recover", .serialized)
struct ResidentHelperTests {
    /// A directory with the program, its socket and its record.
    private struct Fixture {
        let directory: URL
        let helper: URL
        let request = DeviceInputRequest(udid: "u", input: .home)
        /// Long when the program serves: a busy CI machine needed more than the
        /// 5 seconds of a real command to start it.
        let startTimeout: Duration

        /// - Parameter answers: What each process does with its inputs, by the
        ///   number of the process. The last item repeats.
        ///   ok, outdated, unknown, locked, hang, die, error (after it ran) or refused (before it ran).
        init(_ answers: [[String]], serves: Bool = true) throws {
            startTimeout = serves ? .seconds(60) : .seconds(1)
            // A socket path has a limit of 104 bytes.
            directory = URL(fileURLWithPath: "/tmp/sim-use-rh-\(UUID().uuidString.prefix(6))")
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            helper = directory.appendingPathComponent("helper")
            try JSONEncoder().encode(answers).write(to: directory.appendingPathComponent("answers.json"))
            try Data(Self.program.replacingOccurrences(of: "SERVES", with: serves ? "True" : "False").utf8).write(to: helper)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        }

        func send(timeout: Duration = .seconds(20)) async throws -> CommandAdvisory? {
            try await IOSDeviceInput.send(
                request, helper: helper, timeout: timeout, residentDirectory: directory,
                startTimeout: startTimeout, home: directory)
        }

        func failure(timeout: Duration = .seconds(20)) async -> String? {
            do { _ = try await send(timeout: timeout) } catch { return (error as? IOSDeviceInputError)?.code ?? "\(error)" }
            return nil
        }

        /// One line for each input that a process got: "<mode> <process number>".
        var record: [String] {
            let text = (try? String(contentsOf: directory.appendingPathComponent("record"), encoding: .utf8)) ?? ""
            return text.split(separator: "\n").map(String.init)
        }

        var pids: [pid_t] {
            let text = (try? String(contentsOf: directory.appendingPathComponent("pids"), encoding: .utf8)) ?? ""
            return text.split(separator: "\n").compactMap { pid_t($0) }
        }

        var alive: [pid_t] { pids.filter { DaemonPaths.isProcessAlive(pid: $0) } }

        /// The processes that stay. One that stops removes its files before it
        /// ends, so it can still run for a moment after `send` returns.
        func remaining(atMost count: Int) async throws -> [pid_t] {
            let deadline = ContinuousClock.now + .seconds(5)
            while alive.count > count, .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            return alive
        }

        func remove() {
            for pid in alive { kill(pid, SIGKILL) }
            try? FileManager.default.removeItem(at: directory)
        }

        private static let program = #"""
        #!/usr/bin/env python3
        import json, os, socket, sys, time
        home = os.path.dirname(os.path.abspath(__file__))
        version, mode = sys.argv[1:3]
        def note(name, text):
            with open(os.path.join(home, name), "a") as f: f.write(str(text) + "\n")
        def reply(kind, first, resident):
            codes = {"outdated": "helper_outdated", "unknown": "outcome_unknown", "locked": "device_locked"}
            value = {"ok": kind == "ok", "version": version}
            if kind == "ok": value.update(osVersion="26.7.4", inputServicePID=7)
            else: value["failure"] = {"code": codes[kind], "message": kind}
            if resident: value["resident"] = {"pid": os.getpid(), "isFirstInput": first, "isReusable": kind in ("ok", "locked")}
            return value
        if mode == "send":
            note("record", "send 0")
            print(json.dumps(reply("ok", True, False)))
            sys.exit(0)
        if not SERVES: sys.exit(3)
        udid, identity = sys.argv[3:5]
        note("pids", os.getpid())
        number = len(open(os.path.join(home, "pids")).readlines())
        answers = json.load(open(os.path.join(home, "answers.json")))
        answers = answers[min(number, len(answers)) - 1]
        base = os.path.join(home, udid)
        with open(base + ".pid", "w") as f: f.write(str(os.getpid()))
        if os.path.exists(base + ".sock"): os.unlink(base + ".sock")
        server = socket.socket(socket.AF_UNIX); server.bind(base + ".sock"); server.listen(8)
        count = 0
        while True:
            client, _ = server.accept()
            line = client.makefile().readline()
            if not line: client.close(); continue
            command = json.loads(line)["cmd"]
            if command == "_ping":
                data = {"pid": os.getpid(), "uptimeSeconds": 1, "protocolVersion": 1, "simUseVersion": "",
                        "udid": udid, "connectionIdentity": identity}
            elif command == "_stop": data = {"stopping": True}
            else:
                kind = answers[min(count, len(answers) - 1)]
                note("record", f"serve {number}")
                count += 1
                if kind == "die": os._exit(9)
                if kind == "hang": time.sleep(30)
                if kind in ("error", "refused"):
                    answer = {"ok": False, "error": kind, "kind": "other" if kind == "error" else "permanent"}
                    client.sendall((json.dumps(answer) + "\n").encode()); client.close(); continue
                data = reply(kind, count == 1, True)
            if command == "_stop": os.unlink(base + ".sock"); os.unlink(base + ".pid")
            client.sendall((json.dumps({"ok": True, "data": data}) + "\n").encode()); client.close()
            if command == "_stop":
                time.sleep(0.2)  # a real process also ends a moment after its files are gone
                sys.exit(0)
        """#
    }

    @Test("one process sends all inputs, and counts once")
    func reuse() async throws {
        let fixture = try Fixture([["ok"]])
        defer { fixture.remove() }
        for _ in 0..<5 { #expect(try await fixture.send() == nil) }
        #expect(fixture.record == Array(repeating: "serve 1", count: 5))
        #expect(try InputServiceUse.record(pid: 7, isNewHelper: false, udid: "u", home: fixture.directory).count == 1)
    }

    @Test("a process that cannot reach the device any more is replaced, and the input is sent once")
    func outdated() async throws {
        let fixture = try Fixture([["ok", "outdated"], ["ok"]])
        defer { fixture.remove() }
        for _ in 0..<3 { _ = try await fixture.send() }
        #expect(fixture.record == ["serve 1", "serve 1", "serve 2", "serve 2"])
        #expect(try await fixture.remaining(atMost: 1) == [fixture.pids[1]])
    }

    @Test("an unknown result is not sent again, and the next input gets a new process")
    func unknown() async throws {
        let fixture = try Fixture([["unknown"], ["ok"]])
        defer { fixture.remove() }
        #expect(await fixture.failure() == "outcome_unknown")
        #expect(fixture.record == ["serve 1"])
        #expect(try await fixture.remaining(atMost: 0).isEmpty)
        _ = try await fixture.send()
        #expect(fixture.record == ["serve 1", "serve 2"])
    }

    @Test("an error after the input ran is not sent again")
    func errorAfterDispatch() async throws {
        let fixture = try Fixture([["error"]])
        defer { fixture.remove() }
        #expect(await fixture.failure() == "outcome_unknown")
        #expect(fixture.record == ["serve 1"])
        #expect(try await fixture.remaining(atMost: 0).isEmpty)
    }

    @Test("a request that the server refused before it ran goes to a helper for one input")
    func refusedByServer() async throws {
        let fixture = try Fixture([["refused"]])
        defer { fixture.remove() }
        _ = try await fixture.send()
        #expect(fixture.record == ["serve 1", "send 0"])
    }

    @Test("a process that dies during an input leaves the result unknown, and the next input recovers")
    func crashDuringInput() async throws {
        let fixture = try Fixture([["ok", "die"], ["ok"]])
        defer { fixture.remove() }
        _ = try await fixture.send()
        #expect(await fixture.failure() == "outcome_unknown")
        #expect(fixture.record == ["serve 1", "serve 1"])
        _ = try await fixture.send()
        #expect(fixture.record.last == "serve 2")
        #expect(try await fixture.remaining(atMost: 1) == [fixture.pids[1]])
    }

    @Test("a process that was killed between two inputs is replaced")
    func crashBetweenInputs() async throws {
        let fixture = try Fixture([["ok"]])
        defer { fixture.remove() }
        _ = try await fixture.send()
        kill(try #require(fixture.pids.first), SIGKILL)
        _ = try await fixture.send()
        #expect(fixture.record == ["serve 1", "serve 2"])
        #expect(try await fixture.remaining(atMost: 1) == [fixture.pids[1]])
    }

    @Test("a process that hangs is stopped, and the result is unknown")
    func hang() async throws {
        let fixture = try Fixture([["hang"], ["ok"]])
        defer { fixture.remove() }
        #expect(await fixture.failure(timeout: .milliseconds(500)) == "outcome_unknown")
        #expect(try await fixture.remaining(atMost: 0).isEmpty)
        #expect(fixture.record == ["serve 1"])
    }

    @Test("a refusal by the device keeps the process")
    func refusal() async throws {
        let fixture = try Fixture([["ok", "locked", "ok"]])
        defer { fixture.remove() }
        _ = try await fixture.send()
        #expect(await fixture.failure() == "device_locked")
        _ = try await fixture.send()
        #expect(fixture.pids.count == 1)
    }

    @Test("a new build of the helper replaces the running process")
    func newBuild() async throws {
        let fixture = try Fixture([["ok"]])
        defer { fixture.remove() }
        _ = try await fixture.send()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: fixture.helper.path)
        _ = try await fixture.send()
        #expect(fixture.record == ["serve 1", "serve 2"])
        #expect(try await fixture.remaining(atMost: 1) == [fixture.pids[1]])
    }

    @Test("when no process can stay, a helper for one input sends it")
    func fallback() async throws {
        let fixture = try Fixture([["ok"]], serves: false)
        defer { fixture.remove() }
        _ = try await fixture.send()
        #expect(fixture.record == ["send 0"])
    }
}
