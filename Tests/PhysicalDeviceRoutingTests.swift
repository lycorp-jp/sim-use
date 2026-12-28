// SPDX-License-Identifier: Apache-2.0
@testable import SimUse
@testable import iOSSimBackend
@testable import iOSDeviceBackend
import ArgumentParser
import DeviceInputProtocol
import Foundation
import SimUseCore
import Testing

/// Top-level routing of physical iOS devices (#115 PR C): the three
/// supported verbs route to the audit/CoreDevice backends, everything
/// else rejects per verb with a `TargetCapabilityError` naming the
/// reason and the nearest alternative — before any device I/O, so all
/// of this runs without hardware.
@Suite("Physical iOS device routing")
struct PhysicalDeviceRoutingTests {
    /// Modern-shape UDID of no device, new for each run: a connected device,
    /// or the files of an earlier run, cannot change a result.
    static let physical = "00008130-FFFF" + (0..<12).map { _ in String("0123456789ABCDEF".randomElement()!) }.joined()

    // MARK: - Rejecting verbs

    @Test(
        "every non-routed verb rejects a physical UDID with the capability boundary",
        arguments: [
            "app-state --reset",
            "button lock",
            "button home --duration 1",
            "gesture pinch-in --step-ms 5",
            "gesture rotate-cw",
            "gesture scroll-up --duration 5",
            "gesture pinch-out --coordinate-space native",
            "long-press '#send' --duration 5",
            "long-press -x 10 -y 10 --duration 5",
            "long-press -x 10 -y 10 --coordinate-space native",
            "long-press -x 10 -y 10 --fingers 2",
            "multi-touch --x1 1 --y1 1 --x2 2 --y2 2 --x1-end 3 --y1-end 3 --x2-end 4 --y2-end 4",
            "paste hello --replace",
            "paste hello --via-menu --target-id field",
            "key 4 --duration 5",
            "key 255",
            "key-combo --modifiers 4 --key 5",
            "key-sequence --keycodes 4,0",
            "record-video",
            "stream-video",
            "swipe 1,2 3,4 --duration 5",
            "swipe 1,2 3,4 --coordinate-space native",
            "tap -x 10 -y 10 --coordinate-space native",
            "touch -x 1 -y 1 --down --up --coordinate-space native",
            "touch -x 1 -y 1 --down --up --delay 5",
        ]
    )
    func nonRoutedVerbsReject(invocation: String) async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure(
            "\(invocation) --device \(Self.physical)"
        )
        #expect(result.exitCode != 0, "\(invocation) must not succeed against a physical UDID")
        #expect(result.output.contains("not supported on physical iOS devices"), "\(invocation): \(result.output)")
        let command = invocation.prefix { $0 != " " }
        #expect(result.output.contains("`\(command)"), "\(invocation) must name its own command: \(result.output)")
        // Every rejection carries a recovery pointer on the hint channel.
        #expect(result.output.contains("Hint:"), "\(invocation): \(result.output)")
    }

    @Test("touch refuses a hold that is too long with its own option and the limit")
    func touchDelayLimit() throws {
        let touch = try Touch.parse(["-x", "1", "-y", "1", "--down", "--up", "--delay", "5", "--device", Self.physical])
        let rejection = try #require(touch.physicalFormRejection())
        #expect(rejection.verb == "touch --delay 5.0")
        #expect(rejection.reason.contains("shorter than 5 seconds"))
        #expect(rejection.hint == "Use a shorter --delay.")
        let short = try Touch.parse(["-x", "1", "-y", "1", "--down", "--up", "--delay", "4.9", "--device", Self.physical])
        #expect(short.physicalFormRejection() == nil)
    }

    @Test("a hold above the limit of the simulator also gives the limit of a physical device")
    func touchDelayAboveEveryLimit() async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure("touch -x 1 -y 1 --down --up --delay 11 --device \(Self.physical)")
        #expect(result.exitCode != 0)
        #expect(result.output.contains("shorter than 5 seconds on a physical iOS device"), "\(result.output)")
    }

    @Test("the refusal of a split touch takes any coordinate", arguments: [(100.5, "101"), (1e20, "100000000000000000000")])
    func splitTouchCoordinate(x: Double, text: String) {
        #expect(SplitTouchRedirect.message(target: "Android", x: x, y: 1, udid: "U").contains("--x \(text) --y 1 "))
    }

    @Test("touch refuses a split touch with the same text as on Android", arguments: ["--down", "--up"])
    func splitTouch(half: String) async throws {
        for (udid, target) in [(Self.physical, "physical iOS devices"), ("emulator-5554", "Android")] {
            let result = try await TestHelpers.runSimUseCommandAllowFailure("touch -x 1 -y 1 \(half) --device \(udid)")
            #expect(result.exitCode != 0)
            let text = SplitTouchRedirect.message(target: target, x: 1, y: 1, udid: udid)
            #expect(result.output.contains(text), "\(result.output)")
        }
    }

    @Test("App commands validate their input on a device", arguments: ["launch bad/id", "terminate bad/id", "install /missing/app.apk"])
    func appValidation(command: String) async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure("\(command) --device \(Self.physical) --json")
        #expect(result.exitCode == 1)
        #expect(result.output.contains(command.hasPrefix("install") ? "No such file" : "not a bundle id"))
    }

    @Test("a physical UDID arriving via SIM_USE_DEVICE routes identically to --device")
    func envVarRoutesLikeExplicitFlag() async throws {
        // The physical check runs on the resolved value, not the flag —
        // pin that the env-var path lands in the same per-verb
        // capability rejection.
        let result = try await TestHelpers.runSimUseCommandAllowFailure(
            "paste hello --replace",
            environment: ["SIM_USE_DEVICE": Self.physical]
        )
        #expect(result.exitCode != 0)
        #expect(result.output.contains("not supported on physical iOS devices"))
    }

    @Test("a rejecting verb honours --json with the standard error envelope")
    func rejectionSpeaksJSON() async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure(
            "paste hello --replace --json --device \(Self.physical)"
        )
        #expect(result.exitCode != 0)
        #expect(result.output.contains("\"ok\":false"))
        #expect(result.output.contains("not supported on physical iOS devices"))
        #expect(result.output.contains("\"hint\""))
    }

    @Test("the ios namespace stays simulator-only and points at the routed surface")
    func iosNamespaceStillRejects() async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure(
            "ios describe-ui --device \(Self.physical)"
        )
        #expect(result.exitCode != 0)
        #expect(result.output.contains("physical iOS device"))
        // The hint now points at the top-level routed verbs, not only
        // at the ios-device namespace.
        #expect(result.output.contains("sim-use ui"))
    }

    @Test("Device text needs the frame reader", arguments: ["type hello", "paste hello", "keyboard-state"])
    func noAuditInput(command: String) async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure(
            "\(command) --device \(Self.physical)", environment: ["SIM_USE_DEVICE_READ": "audit"])
        #expect(result.exitCode != 0)
        #expect(result.output.contains("SIM_USE_DEVICE_READ is audit"))
    }

    @Test("Physical type refuses unsupported text without printing it or starting a helper")
    func typeValidation() async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure("type 'private字' --json --device \(Self.physical)")
        #expect(result.exitCode != 0)
        #expect(result.output.contains("ASCII"))
        #expect(!result.output.contains("private字"))
    }

    // MARK: - Tap form decision table

    private func rejection(
        _ argv: [String]
    ) throws -> TargetCapabilityError? {
        let tap = try Tap.parse(argv + ["--device", Self.physical])
        return Tap.physicalFormRejection(targeting: tap.targeting, duration: tap.duration, multiTouch: tap.multiTouch)
    }

    @Test("tap rejects the forms that a physical device cannot honour")
    func tapFormsReject() throws {
        // (argv, fragment expected in the verb field)
        let rejected: [([String], String)] = [
            (["--point", "10,10", "--fingers", "2"], "--fingers"),
            (["--point", "10,10", "--duration", "5"], "--duration"),
            (["--point", "10,10", "--coordinate-space", "native"], "--coordinate-space native"),
            (["--label", "Send", "--duration", "5"], "--duration"),
            (["--label", "Send", "--fingers", "2"], "--fingers"),
        ]
        for (argv, fragment) in rejected {
            let error = try rejection(argv)
            #expect(error != nil, "\(argv) should reject on physical iOS")
            #expect(error?.verb.contains(fragment) == true, "\(argv) → \(error?.verb ?? "nil")")
            #expect(error?.hint != nil, "\(argv) rejection must carry an alternative")
        }
    }

    @Test("tap takes a point, and an element by its identifier, name, value or place")
    func tapFormsRoute() throws {
        let routed: [[String]] = [
            ["#BackButton"],
            ["--id", "BackButton"],
            ["--label", "Send"],
            ["--label-contains", "Send", "--element-type", "Button"],
            ["--value", "on"],
            ["--label-regex", "^Send$"],
            ["--label", "Send", "--frame", "minY=0.7r"],
            ["-x", "10", "-y", "10"],
            ["-x", "10", "-y", "10", "--coordinate-space", "ui"],
            ["--point", "10,10", "--duration", "4.9"],
            ["@3"], ["#3"], ["#2@2"],
            ["--label", "Send", "--duration", "0.5", "--wait-timeout", "5"],
            ["--label", "Send", "--expect", "Sent"],
            // Plain waits are honoured, not rejected.
            ["--label", "Send", "--pre-delay", "0.2", "--post-delay", "0.2"],
        ]
        for argv in routed {
            #expect(try rejection(argv) == nil, "\(argv) should route on physical iOS")
        }
    }

    @Test("the accessibility action finds an element only by its identifier or label")
    func activationSelector() throws {
        #expect(try PhysicalTap.activationSelector(.id("send"), hasFrame: false, reason: "").identifier == "send")
        #expect(try PhysicalTap.activationSelector(.label("Send"), hasFrame: false, reason: "").label == "Send")
        #expect(try PhysicalTap.activationSelector(.labelContains("Se"), hasFrame: false, reason: "").labelContains == "Se")
        for (query, hasFrame) in [(AccessibilityQuery.value("on"), false), (.labelRegex(pattern: "^S"), false), (.id("send"), true)] {
            #expect { _ = try PhysicalTap.activationSelector(query, hasFrame: hasFrame, reason: "No tunnel.") } throws: {
                ($0 as? TargetCapabilityError)?.reason.contains("No tunnel.") == true
            }
        }
    }

    @Test("what needs the positions says so where they are not available", arguments: [
        "long-press '#send'", "tap '#send' --duration 0.5", "tap '#send' --expect Sent", "tap '#send' --wait-timeout 1",
        "tap -x 1 -y 1 --expect Sent", "wait --stable", "wait --label Sent --absent",
    ])
    func needsPositions(invocation: String) async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure(
            "\(invocation) --device \(Self.physical)", environment: ["SIM_USE_DEVICE_READ": "audit"])
        #expect(result.exitCode != 0)
        #expect(result.output.contains("not supported on physical iOS devices"), "\(result.output)")
        #expect(result.output.contains("SIM_USE_DEVICE_READ is audit"), "\(result.output)")
        #expect(result.output.contains("Hint:"), "\(result.output)")
    }

    @Test("a number without an earlier read is refused before the device is asked")
    func numberWithoutRead() async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure("tap @3 --device \(Self.physical)")
        #expect(result.exitCode != 0)
        #expect(result.output.contains("Run `sim-use describe-ui"), "\(result.output)")
    }

    @Test("a #id alias containing @ stays a literal identifier, matching the simulator grammar")
    func literalIdWithAtSignRoutes() throws {
        #expect(try rejection(["#feed@home"]) == nil)
    }

    // MARK: - Result shapes

    private struct AuditFailure: Error {}

    private func error(_ unavailable: DeviceScreenReader.Unavailable, point: CoordinatePair? = nil) async -> Error? {
        await #expect(throws: (any Error).self) {
            try await DescribeUI.withoutPositions(unavailable, point: point, udid: Self.physical) { throw AuditFailure() }
        }
    }

    @Test("ui keeps the way to recover when no other read gives a result")
    func describeUIServiceStuck() async throws {
        let stuck = DeviceScreenReader.Unavailable(didNotStart: TranslatorSessionError.noAnswer)
        for point in [nil, CoordinatePair(x: 10, y: 20)] {
            let failure = await error(stuck, point: point) as? DeviceReadError
            #expect(failure?.code == "device_service_stuck")
            #expect(failure?.hint?.contains("look at its `ui` before you repeat an action") == true)
        }
        // Another fault of the device is no missing capability.
        let fault = DeviceScreenReader.Unavailable(reason: "The connection ended", isFault: true)
        #expect((await error(fault, point: .init(x: 10, y: 20)) as? DeviceReadError)?.code == "device_unreadable")
        #expect(await error(fault) is AuditFailure)
        // A version of iOS without the read is one.
        #expect(await error(.init(reason: "iOS 18"), point: .init(x: 10, y: 20)) is TargetCapabilityError)

        let audit = IOSDeviceCommand.UI.ExecutionResult(outline: "", rows: [], elements: 0, nodes: 0, elapsedMs: 1)
        let result = try await DescribeUI.withoutPositions(stuck, point: nil, udid: Self.physical) { audit }
        #expect(result.commandAdvisory?.message.contains(stuck.hint) == true)
    }

    @Test("the physical describe-ui envelope states its restricted shape")
    func describeUIPhysicalShape() throws {
        let device = IOSDeviceCommand.UI.ExecutionResult(
            outline: "Button  \"Friends\"",
            rows: [.init(depth: 0, role: "Button", label: "Friends", identifier: nil)],
            elements: 1,
            nodes: 3,
            elapsedMs: 700
        )
        let result = DescribeUI.physicalExecutionResult(from: device, reason: "No tunnel")

        #expect(result.deviceRead == DeviceReadReport(method: .audit, reason: "No tunnel"))
        #expect(result.commandAdvisory?.kind == .devicePositionsUnavailable)
        #expect(result.commandAdvisory?.message.contains("No tunnel") == true)
        #expect(result.platform == "ios")
        #expect(result.kind == "physical")
        #expect(result.raw == nil)
        #expect(result.entries.isEmpty)
        #expect(result.lists.isEmpty)
        #expect(result.screen == nil)
        // Byte-identical to what `ios-device ui` prints, summary line included.
        #expect(result.outline == "Button  \"Friends\"\n\n1 elements (3 nodes) in 700 ms\n")

        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        #expect(json.contains("\"kind\":\"physical\""))
        #expect(!json.contains("\"screen\""))
    }

    @Test("simulator and Android describe-ui envelopes are unchanged: no kind, screen present")
    func describeUISimShapeUnchanged() throws {
        let result = IOSSimDescribeUICommand.ExecutionResult(
            platform: "ios",
            raw: nil,
            outline: "outline",
            entries: [],
            lists: [],
            screen: .init(x: 0, y: 0, width: 390, height: 844),
            appLabel: "App",
            appPackage: "com.example"
        )
        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        #expect(!json.contains("\"kind\""))
        #expect(json.contains("\"screen\""))
    }

    @Test("the physical tap result carries the matched element and no coordinates")
    func tapPhysicalResultShape() throws {
        let result = IOSSimTapCommand.ExecutionResult(
            action: "Activate", role: "Button", label: "Friends", identifier: "friends"
        )
        #expect(result.kind == "physical")
        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        #expect(!json.contains("\"x\""))
        #expect(json.contains("\"kind\":\"physical\""))
        #expect(json.contains("\"action\":\"Activate\""))

        // Coordinate results stay byte-compatible: x/y present, no new keys.
        let sim = IOSSimTapCommand.ExecutionResult(x: 10, y: 20)
        let simJSON = String(decoding: try JSONEncoder().encode(sim), as: UTF8.self)
        #expect(simJSON.contains("\"x\":10"))
        #expect(!simJSON.contains("\"kind\""))
        #expect(!simJSON.contains("\"action\""))

        // Payloads from an older daemon (x/y only) still decode.
        let decoded = try JSONDecoder().decode(
            IOSSimTapCommand.ExecutionResult.self,
            from: Data("{\"x\":1.5,\"y\":2.5}".utf8)
        )
        #expect(decoded.x == 1.5)
        #expect(decoded.kind == nil)
    }

    @Test("describe-ui payloads from an older daemon (screen present, no kind) still decode")
    func describeUIOldPayloadDecodes() throws {
        // Rolling-upgrade fixture: the pre-#115 wire shape with a
        // required `screen` and no `kind` key must keep decoding after
        // `screen` went optional and `kind` was added.
        let old = """
        {"platform":"ios","raw":null,"outline":"o","entries":[],"lists":[],
         "screen":{"x":0,"y":0,"width":390,"height":844},
         "appLabel":"App","appPackage":"com.example"}
        """
        let decoded = try JSONDecoder().decode(
            IOSSimDescribeUICommand.ExecutionResult.self,
            from: Data(old.utf8)
        )
        #expect(decoded.screen == .init(x: 0, y: 0, width: 390, height: 844))
        #expect(decoded.kind == nil)
    }

    @Test("the routed tap success line matches the ios-device namespace byte-for-byte")
    func tapSummaryLineParity() throws {
        let shared = IOSSimTapCommand.ExecutionResult(
            action: "Activate", role: "Button", label: "sim-use Playground", identifier: "BackButton"
        )
        let namespace = IOSDeviceCommand.Tap.summaryLine(.init(
            action: "Activate", role: "Button", label: "sim-use Playground", identifier: "BackButton"
        ))
        #expect(shared.summaryLine == namespace)

        // Coordinate results keep the historic line.
        #expect(IOSSimTapCommand.ExecutionResult(x: 10.0, y: 20.0).summaryLine
            == "✓ Tap at (10.0, 20.0) completed successfully")
    }

    // MARK: - Gesture presets

    @Test("a preset becomes one input in the present orientation of the screen", arguments: [
        ("scroll-up", DeviceInputRequest.Input.swipe(
            from: DevicePoint(x: 600, y: 500), to: DevicePoint(x: 600, y: 300), duration: 0.5, delta: 25)),
        ("swipe-from-left-edge --duration 0.2 --delta 10", .swipe(
            from: DevicePoint(x: 20, y: 400), to: DevicePoint(x: 1180, y: 400), duration: 0.2, delta: 10)),
        ("pinch-out", .pinch(center: DevicePoint(x: 600, y: 400), radius: 120, scale: 2, duration: 0.5)),
        ("pinch-in --center-x 300 --center-y 200 --radius 100 --scale 0.25 --duration 1", .pinch(
            center: DevicePoint(x: 300, y: 200), radius: 100, scale: 0.25, duration: 1)),
    ])
    func gestureInput(arguments: String, expected: DeviceInputRequest.Input) throws {
        let gesture = try Gesture.parse(arguments.split(separator: " ").map(String.init))
        #expect(gesture.physicalInput(width: 1200, height: 800) == expected)
    }

    @Test("both ends of both fingers must be on the screen")
    func pinchPoints() {
        func points(scale: Double) -> [DevicePoint] {
            DeviceInputRequest(
                udid: "u", input: .pinch(center: DevicePoint(x: 300, y: 200), radius: 100, scale: scale, duration: 1)).points
        }
        #expect(points(scale: 2) == [DevicePoint(x: 100, y: 200), DevicePoint(x: 500, y: 200)])
        #expect(points(scale: 0.5) == [DevicePoint(x: 200, y: 200), DevicePoint(x: 400, y: 200)])
    }

    // MARK: - Daemon exclusion (#120 not landed)

    /// The daemon that runs commands is only for simulators and Android. Input
    /// at a point is not in the list: it has a helper process of its own, which
    /// uses the same directory (see `ResidentHelperTests`).
    @Test(
        "a physical target never starts the command daemon",
        arguments: ["type hi", "ui", "tap --label Save"]
    )
    func physicalTargetStaysOutOfDaemon(command: String) async throws {
        let result = try await TestHelpers.runSimUseCommandAllowFailure("\(command) --device \(Self.physical)")
        // `tap` reads the screen first, and stops when that read fails.
        let failures = ["physical iOS device", "Nothing was sent"]
        #expect(result.exitCode != 0 && failures.contains { result.output.contains($0) }, "\(command): \(result.output)")
        // The log file is the reliable trace: a daemon that finds no target
        // stops at once and removes its pidfile and socket.
        let paths = DaemonPaths(udid: Self.physical)
        for file in [paths.logfileURL, paths.pidfileURL, paths.socketURL] {
            #expect(!FileManager.default.fileExists(atPath: file.path), "\(command) left \(file.path)")
        }
    }
}
