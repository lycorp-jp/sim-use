// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
@testable import SimUseCore
import Foundation
import Testing

/// A tap on an element of which only a part shows goes to its centre, which can
/// be outside the screen.
@Suite("Targets whose tap point is outside the screen")
@MainActor
struct OffScreenTargetTests {
    // iPhone 17 Pro, Settings: the last row shows 8 points.
    private let passcode = node("Button", "Passcode", (16, 866, 370, 52), id: "passcode")

    private static func node(
        _ type: String, _ label: String, _ frame: (Double, Double, Double, Double), id: String? = nil,
        activation: (Double, Double)? = nil, children: [[String: Any]] = []
    ) -> [String: Any] {
        var node: [String: Any] = [
            "type": type, "AXLabel": label, "pid": 999_999, "children": children,
            "frame": ["x": frame.0, "y": frame.1, "width": frame.2, "height": frame.3],
        ]
        node["AXUniqueId"] = id
        node["activation_point"] = activation.map { ["x": $0.0, "y": $0.1] }
        return node
    }

    private func node(
        _ type: String, _ label: String, _ frame: (Double, Double, Double, Double), activation: (Double, Double)? = nil
    ) -> [String: Any] {
        Self.node(type, label, frame, activation: activation)
    }

    private func app(_ children: [[String: Any]]) -> [String: Any] {
        Self.node("Application", "App", (0, 0, 402, 874), children: children)
    }

    private func decode(_ node: [String: Any]) throws -> AccessibilityElement {
        try JSONDecoder().decode(AccessibilityElement.self, from: JSONSerialization.data(withJSONObject: node))
    }

    /// The last screen of `screens` stays.
    private func resolve(
        _ query: AccessibilityQuery, on screens: [[String: Any]]..., waitTimeout: TimeInterval = 0,
        touch: AccessibilityTargetResolver.TouchPolicy = .activation, interfaceSize: (Double, Double)? = nil
    ) async throws -> (x: Double, y: Double) {
        var screens = screens
        return try await AccessibilityPoller.resolveWithPollingHIDTarget(
            query: query, simulatorUDID: "U", waitTimeout: waitTimeout, pollInterval: 0.01,
            screenProvider: { _ in
                let screen = screens.count > 1 ? screens.removeFirst() : screens[0]
                return .init(roots: [try decode(app(screen))], calibration: nil, interfaceSize: interfaceSize)
            },
            touch: touch, logger: SimUseLogger(writeToStdErr: false)
        ).ui
    }

    @Test("a selector is refused, with the part that shows and a scroll that finds the element")
    func selectors() async throws {
        for (query, option) in [
            (AccessibilityQuery.label("Passcode"), "--until 'Passcode'"), (.id("passcode"), "--until-id 'passcode'"),
            (.labelContains("Pass"), "--until-label-contains 'Pass'"),
        ] {
            let error = try #require(await #expect(throws: ElementResolutionError.self) { try await resolve(query, on: [passcode]) })
            let message = try #require(error.errorDescription)
            #expect(message.contains("only partly on the screen"))
            #expect(message.contains("(201,892), outside the 402x874 screen"))
            #expect(message.contains("(16,866 370x8)"))
            #expect(error.hint?.contains("`sim-use scroll down \(option)`") == true)
        }
    }

    @Test("the direction of the scroll follows the side", arguments: [
        (0.0, -40.0, "up"), (0, 860, "down"), (-90, 300, "left"), (390, 300, "right"),
    ])
    func direction(x: Double, y: Double, name: String) async throws {
        let row = node("Button", "Row", (x, y, 100, 50))
        let error = await #expect(throws: ElementResolutionError.self) { try await resolve(.label("Row"), on: [row]) }
        #expect(error?.hint?.contains("scroll \(name) ") == true)
    }

    @Test("an element with its centre on the screen is tapped there")
    func centreOnScreen() async throws {
        #expect(try await resolve(.label("Row"), on: [node("Button", "Row", (0, 823, 100, 100))]) == (50, 873))
        await #expect(throws: ElementResolutionError.self) {
            try await resolve(.label("Row"), on: [node("Button", "Row", (0, 824, 100, 100))])
        }
    }

    @Test("an activation point on the screen is tapped, but a long press goes to the centre")
    func activationPoint() async throws {
        let row = node("CheckBox", "Haptics", (0, 860, 402, 60), activation: (360, 868))
        #expect(try await resolve(.label("Haptics"), on: [row]) == (360, 868))
        await #expect(throws: ElementResolutionError.self) { try await resolve(.label("Haptics"), on: [row], touch: .center) }
    }

    @Test("an element that is larger than the screen")
    func large() async throws {
        let article = node("StaticText", "Article", (0, 200, 402, 3000))
        let error = await #expect(throws: ElementResolutionError.self) { try await resolve(.label("Article"), on: [article]) }
        #expect(error?.errorDescription?.contains("The part that shows is (0,200 402x674).") == true)
        #expect(error?.hint?.contains("tap coordinates in it") == true)
    }

    @Test("an element that does not show at all")
    func hidden() async throws {
        let error = await #expect(throws: ElementResolutionError.self) {
            try await resolve(.label("Far"), on: [node("Button", "Far", (0, 2000, 402, 50))])
        }
        #expect(error?.errorDescription?.contains("is outside the screen") == true)
        #expect(error?.hint?.contains("coordinates") == false)
    }

    @Test("--wait-timeout waits until the element is on the screen")
    func wait() async throws {
        let arrived = Self.node("Button", "Passcode", (16, 700, 370, 52), id: "passcode")
        #expect(try await resolve(.label("Passcode"), on: [passcode], [passcode], [arrived], waitTimeout: 30) == (201, 726))
        await #expect(throws: ElementResolutionError.self) {
            try await resolve(.label("Passcode"), on: [passcode], waitTimeout: 0.05)
        }
    }

    /// The root of an open iPhone Duo in landscape keeps its portrait frame.
    @Test("the size of the interface counts, not the frame of the root")
    func interfaceSize() async throws {
        let icon = node("Button", "Icon", (700, 300, 60, 60))
        #expect(try await resolve(.label("Icon"), on: [icon], interfaceSize: (951, 669)) == (730, 330))
        await #expect(throws: ElementResolutionError.self) { try await resolve(.label("Icon"), on: [icon]) }
    }

    /// Two apps: the outline lists the first one, also when the other is larger.
    @Test("the screen is the one of the outline")
    func twoApps() async throws {
        let row = node("Button", "Row", (16, 866, 370, 52))
        let roots = [app([row]), Self.node("Application", "Other", (0, 0, 402, 950))]
        await #expect(throws: ElementResolutionError.self) {
            try await AccessibilityPoller.resolveWithPollingHIDTarget(
                query: .label("Row"), simulatorUDID: "U", waitTimeout: 0, pollInterval: 0.01,
                screenProvider: { _ in .init(roots: try roots.map(decode), calibration: nil) },
                logger: SimUseLogger(writeToStdErr: false))
        }
        await #expect(throws: OffScreenTargetError.self) { try await tapNumber(row, others: Array(roots.dropFirst())) }
    }

    @Test("a batch takes the size of the calibration only when it is the root turned")
    func batchScreen() throws {
        func size(_ native: NativePortraitSize, _ orientation: DisplayOrientation) throws -> [Double]? {
            let calibration = OrientationCalibration(orientation: orientation, native: native, probesUsed: 0, advisory: nil)
            return AccessibilityPoller.turnedSize(of: [try decode(app([]))], calibration).map { [$0.width, $0.height] }
        }
        #expect(try size(.init(width: 402, height: 874), .landscapeLeft) == [874, 402])
        #expect(try size(.init(width: 402, height: 874), .portrait) == nil)
        #expect(try size(.init(width: 402, height: 950), .portrait) == nil)
    }

    @Test("a name that a shell would take apart")
    func quoting() throws {
        let place = try #require(OffScreenTarget(
            point: (50, 900), frame: .init(x: 0, y: 870, width: 100, height: 60), screen: .init(x: 0, y: 0, width: 402, height: 874)))
        #expect(place.hint(until: ("--until", "Don't")).contains(#"`sim-use scroll down --until 'Don'\''t'`"#))
        #expect(place.hint(until: ("--until", "a\nb")).contains("`sim-use scroll down`"))
        #expect(place.hint(until: ("--until", String(repeating: "a", count: 61))).contains("`sim-use scroll down`"))
    }

    // MARK: - Numbers

    private func tapNumber(
        _ node: [String: Any], others: [[String: Any]] = [], touch: AccessibilityTargetResolver.TouchPolicy = .activation,
        live: [String: Any]? = nil, atPoint: [[String: Any]] = [], calibration: OrientationCalibration? = nil,
        app liveApp: (([[String: Any]]) -> [String: Any])? = nil
    ) async throws -> (x: Int, y: Int) {
        func result(_ nodes: [[String: Any]]) throws -> AccessibilityFetcher.FetchResult {
            .init(data: try JSONSerialization.data(withJSONObject: nodes), calibration: calibration)
        }
        let udid = "00000000-0000-0000-0000-000000000000"
        let (outline, app, pid) = IOSSimDescribeUICommand.render(try result([app([node])] + others), udid: udid)
        let payload = OutlineCache.makePayload(outline: outline, udid: udid, appPackage: app, processID: pid)
        let entry = try #require(payload.entries.first { $0.label == node["AXLabel"] as? String })
        let (match, _, _) = try await IOSSimTapCommand.verifiedTarget(entry, cached: payload, touch: touch) { point in
            try result(point == nil ? [(liveApp ?? self.app)([live ?? node])] + others : atPoint)
        }
        return touch == .activation ? (match.touchX, match.touchY) : (match.x, match.y)
    }

    @Test("a number is refused too")
    func numbers() async throws {
        let error = try #require(await #expect(throws: OffScreenTargetError.self) { try await tapNumber(passcode) })
        let message = try #require(error.errorDescription)
        #expect(message.contains(#"Button "Passcode" is only partly on the screen"#))
        #expect(message.contains("(16,866 370x8)"))
        #expect(message.contains("Nothing was sent."))
        #expect(error.hint?.contains("--until-id 'passcode'") == true)
    }

    @Test("a number with an activation point on the screen is tapped there")
    func numberWithActivationPoint() async throws {
        let row = node("CheckBox", "Haptics", (0, 860, 402, 60), activation: (360, 868))
        #expect(try await tapNumber(row) == (360, 868))
        await #expect(throws: OffScreenTargetError.self) { try await tapNumber(row, touch: .center) }
    }

    @Test("a point read that finds the element does not let it pass")
    func probeFindsTarget() async throws {
        await #expect(throws: OffScreenTargetError.self) { try await tapNumber(passcode, atPoint: [passcode]) }
        // It is on the screen by now.
        let arrived = Self.node("Button", "Passcode", (16, 700, 370, 52), id: "passcode")
        #expect(try await tapNumber(passcode, live: arrived, atPoint: [passcode]) == (201, 726))
    }

    @Test("a point read does not let an element pass when the screen became smaller")
    func probeAfterScreenChange() async throws {
        let row = Self.node("Button", "Row", (16, 700, 370, 52), id: "row")
        #expect(try await tapNumber(row, atPoint: [row]) == (201, 726))
        let small = OrientationCalibration(orientation: .portrait, native: .init(width: 402, height: 720), probesUsed: 0, advisory: nil)
        await #expect(throws: OffScreenTargetError.self) {
            try await tapNumber(row, atPoint: [row], calibration: small) { Self.node("Application", "App", (0, 0, 402, 720), children: $0) }
        }
    }

    // MARK: - Batch

    @Test("a batch step waits for a page that comes in, and fails when the target stays outside")
    func batch() async throws {
        func run(_ reads: [Double], cached: Bool = false) async throws -> Int {
            var reads = reads, count = 0
            let context = BatchContext(
                simulatorUDID: "FAKE-UDID", axCachePolicy: .perBatch, typeSubmissionMode: .chunked, typeChunkSize: 200,
                quiet: 0.01, restLimit: reads.count > 1 ? 60 : 0.3,
                fetchElements: { _, _ in
                    count += 1
                    let y = reads.count > 1 ? reads.removeFirst() : reads[0]
                    return [try decode(app([node("Button", "Target", (0, y, 100, 40))]))]
                },
                calibrator: { _, _, _ in .identity() }
            )
            // As a swipe does, which needs the calibration.
            if cached { _ = try await context.accessibilityRoots(logger: SimUseLogger(writeToStdErr: false)) }
            context.willRun([.hidMergeable(.tapAt(x: 1, y: 1))])
            context.beginStep()
            _ = try await BatchStepParser.parseStepTokens(
                ["tap", "--label", "Target"], globalUDID: "FAKE-UDID", context: context,
                logger: SimUseLogger(writeToStdErr: false))
            return count
        }
        #expect(try await run([870, 500, 100, 100]) == 4)
        // A step scrolled after the snapshot.
        #expect(try await run([870, 100, 100], cached: true) == 3)
        let error = await #expect(throws: ElementResolutionError.self) { _ = try await run([870]) }
        #expect(error?.errorDescription?.contains("only partly on the screen") == true)
    }
}
