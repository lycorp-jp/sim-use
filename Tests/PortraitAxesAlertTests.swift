// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

private let iPhone = NativePortraitSize(width: 402, height: 874)
private let duo = NativePortraitSize(width: 669, height: 951)
private let iPad = NativePortraitSize(width: 744, height: 1133)

private typealias Element = (role: String, label: String, frame: CGRect)

/// Raw frames of the location alert of Maps, iPhone 17 / iOS 27.2, landscape-left.
private let location: [Element] = [
    ("AXStaticText", "Allow “Maps” to use your location?", CGRect(x: 30, y: 307, width: 42.33, height: 260)),
    ("AXStaticText", "Your location is used to show your position.", CGRect(x: 79.67, y: 307, width: 98, height: 260)),
    ("AXButton", "Allow Once", CGRect(x: 198, y: 293, width: 48, height: 288)),
    ("AXButton", "Allow While Using App", CGRect(x: 254, y: 293, width: 48, height: 288)),
    ("AXButton", "Don’t Allow", CGRect(x: 310, y: 293, width: 48, height: 288)),
]

/// Raw frames of the same alert on the open iPhone Duo / iOS 27.2, landscape-left. The labels are translated.
private let duoLeft: [Element] = [
    ("AXStaticText", "Allow “Maps” to use your location?", CGRect(x: 177.33, y: 345.33, width: 20.33, height: 260)),
    ("AXStaticText", "Your location is used to show your position.", CGRect(x: 205.33, y: 345.33, width: 78, height: 260)),
    ("AXButton", "Allow Once", CGRect(x: 303.67, y: 331.33, width: 48, height: 288)),
    ("AXButton", "Allow While Using App", CGRect(x: 359.67, y: 331.33, width: 48, height: 288)),
    ("AXButton", "Don’t Allow", CGRect(x: 415.67, y: 331.33, width: 48, height: 288)),
]

/// landscape-right.
private let duoRight: [Element] = [
    ("AXStaticText", "Allow “Maps” to use your location?", CGRect(x: 471.33, y: 345.67, width: 20.33, height: 260)),
    ("AXStaticText", "Your location is used to show your position.", CGRect(x: 385.67, y: 345.67, width: 78, height: 260)),
    ("AXButton", "Allow Once", CGRect(x: 317.33, y: 331.67, width: 48, height: 288)),
    ("AXButton", "Allow While Using App", CGRect(x: 261.33, y: 331.67, width: 48, height: 288)),
    ("AXButton", "Don’t Allow", CGRect(x: 205.33, y: 331.67, width: 48, height: 288)),
]

/// Raw frames of the contacts alert of Calendar, iPad mini / iPadOS 27.2. The buttons are side by side.
private let contacts: [Element] = [
    ("AXStaticText", "Calendar would like to access your contacts", CGRect(x: 342, y: 437, width: 21, height: 260)),
    ("AXStaticText", "Names are shown for invitations.", CGRect(x: 369, y: 437, width: 38, height: 260)),
    ("AXButton", "Continue", CGRect(x: 428, y: 423, width: 48, height: 140)),
    ("AXButton", "Don’t Allow", CGRect(x: 428, y: 571, width: 48, height: 140)),
]

/// The same alert after the device turned by 180 degrees.
private func turned(_ elements: [Element], _ native: NativePortraitSize) -> [Element] {
    elements.map { element in
        let frame = element.frame
        return (element.role, element.label, CGRect(
            x: native.width - frame.maxX, y: native.height - frame.maxY, width: frame.width, height: frame.height
        ))
    }
}

private func node(_ element: Element) -> [String: Any] {
    let frame = element.frame
    return [
        "role": element.role, "AXLabel": element.label, "children": [[String: Any]](),
        "frame": ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height],
        "activation_point": ["x": frame.midX, "y": frame.midY],
    ]
}

private func tree(_ elements: [Element], width: Double, height: Double) -> [[String: Any]] {
    [["role": "AXApplication", "frame": ["x": 0.0, "y": 0.0, "width": width, "height": height], "children": elements.map(node)]]
}

private actor Counter {
    private(set) var count = 0
    func add() { count += 1 }
}

@MainActor
private func find(
    _ elements: [Element], _ native: NativePortraitSize, portrait: Bool = false, screen: [Element]? = nil,
    reported: DisplayOrientation? = nil, queries: Counter? = nil
) async -> (alert: PortraitAxesAlert?, probes: Int) {
    var probes = 0
    let alert = await PortraitAxesAlert.find(
        in: tree(elements, width: portrait ? native.width : native.height, height: portrait ? native.height : native.width),
        native: native,
        probe: { point in
            probes += 1
            return (screen ?? elements).first { $0.frame.contains(point) }.map(node)
        },
        authoritative: {
            await queries?.add()
            return reported
        }
    )
    return (alert, probes)
}

/// `find` on a display whose orientation is known. The main screen is the closed Duo.
@MainActor
private func findKnown(
    _ roots: [[String: Any]], _ screen: [Element], _ side: DisplayOrientation
) async -> (alert: PortraitAxesAlert?, probes: Int, queries: Int) {
    var probes = 0
    let queries = Counter()
    let alert = await PortraitAxesAlert.find(
        in: roots, native: NativePortraitSize(width: 466, height: 678),
        known: OrientationCalibration(orientation: side, native: duo, probesUsed: 0, advisory: nil),
        probe: { point in
            probes += 1
            return screen.first { $0.frame.contains(point) }.map(node)
        },
        authoritative: {
            await queries.add()
            return nil
        }
    )
    return (alert, probes, await queries.count)
}

private func frames(_ alert: PortraitAxesAlert, _ elements: [Element], _ native: NativePortraitSize, portrait: Bool = false) -> [String: CGRect] {
    let placed = alert.placed(tree(elements, width: portrait ? native.width : native.height, height: portrait ? native.height : native.width))
    var result: [String: CGRect] = [:]
    for child in placed[0]["children"] as? [[String: Any]] ?? [] {
        result[child["AXLabel"] as? String ?? ""] = OrientationCalibrator.frameRect(of: child)
    }
    return result
}

@Suite("Alert with portrait frames on a landscape screen")
@MainActor
struct PortraitAxesAlertTests {
    @Test("The texts above the buttons give the side, with one hit-test", arguments: [false, true])
    func stackedButtons(isTurned: Bool) async throws {
        let elements = isTurned ? turned(location, iPhone) : location
        let (found, probes) = await find(elements, iPhone)
        let alert = try #require(found)
        #expect(probes == 1)
        #expect(alert.calibration.orientation == (isTurned ? .landscapeRight : .landscapeLeft))
        #expect(alert.calibration.advisory == nil)

        // The alert looks the same on both sides.
        let places = frames(alert, elements, iPhone)
        #expect(places["Allow Once"] == CGRect(x: 293, y: 198, width: 288, height: 48))
        #expect(places["Don’t Allow"] == CGRect(x: 293, y: 310, width: 288, height: 48))
    }

    @Test("Buttons side by side stay side by side", arguments: [false, true])
    func buttonsSideBySide(isTurned: Bool) async throws {
        let elements = isTurned ? turned(contacts, iPad) : contacts
        let (found, probes) = await find(elements, iPad)
        let alert = try #require(found)
        #expect(probes == 1)
        #expect(alert.calibration.orientation == (isTurned ? .landscapeRight : .landscapeLeft))
        #expect(alert.calibration.advisory == nil)
        let places = frames(alert, elements, iPad)
        #expect(places["Continue"] == CGRect(x: 570, y: 428, width: 140, height: 48))
        #expect(places["Don’t Allow"] == CGRect(x: 422, y: 428, width: 140, height: 48))
    }

    @Test("A tap on the placed button goes to its native point", arguments: [false, true])
    func tapPoint(isTurned: Bool) async throws {
        let elements = isTurned ? turned(location, iPhone) : location
        let alert = try #require(await find(elements, iPhone).alert)
        let place = try #require(frames(alert, elements, iPhone)["Allow Once"])
        let native = alert.calibration.probeCGPoint(CGPoint(x: place.midX, y: place.midY))
        #expect(elements[2].frame.contains(native))
    }

    @Test("An ordinary landscape page and a portrait alert get no hit-test")
    func otherScreens() async {
        let page: [Element] = [
            ("AXStaticText", "Title", CGRect(x: 60, y: 20, width: 200, height: 30)),
            ("AXButton", "Done", CGRect(x: 300, y: 200, width: 80, height: 44)),
        ]
        let landscape = await find(page, iPhone)
        #expect(landscape.alert == nil)
        #expect(landscape.probes == 0)
        let portrait = await find(location, iPhone, portrait: true, reported: .portrait)
        #expect(portrait.alert == nil)
        #expect(portrait.probes == 0)
    }

    @Test("A root marked as portrait is turned when the simulator reports landscape", arguments: [false, true])
    func portraitRoot(isTurned: Bool) async throws {
        let elements = isTurned ? turned(location, iPhone) : location
        let side: DisplayOrientation = isTurned ? .landscapeRight : .landscapeLeft
        let (found, probes) = await find(elements, iPhone, portrait: true, reported: side)
        let alert = try #require(found)
        #expect(probes == 0)
        #expect(alert.calibration.orientation == side)
        #expect(alert.calibration.advisory == nil)
        let places = frames(alert, elements, iPhone, portrait: true)
        #expect(places["Don’t Allow"] == CGRect(x: 293, y: 310, width: 288, height: 48))
        let root = alert.placed(tree(elements, width: 402, height: 874))[0]
        #expect(OrientationCalibrator.frameRect(of: root) == CGRect(x: 0, y: 0, width: 874, height: 402))
    }

    @Test("Upright texts on a real portrait screen stay as they are", arguments: [DisplayOrientation.portrait, .portraitUpsideDown])
    func realPortrait(reported: DisplayOrientation) async {
        let (alert, probes) = await find(location, iPhone, portrait: true, reported: reported)
        #expect(alert == nil)
        #expect(probes == 0)
    }

    @Test("A root marked as portrait stays as it is, with a warning, when there is no answer")
    func portraitRootWithoutAnswer() async throws {
        let alert = try #require(await find(location, iPhone, portrait: true).alert)
        #expect(alert.calibration.orientation == .portrait)
        #expect(alert.calibration.advisory?.kind == .orientationCalibrationFallback)
        let roots = tree(location, width: 402, height: 874)
        let root = alert.placed(roots)[0]
        #expect(OrientationCalibrator.frameRect(of: root) == CGRect(x: 0, y: 0, width: 402, height: 874))
        #expect(root["children"] as? NSArray == roots[0]["children"] as? NSArray)
        let button = try #require(location.first { $0.label == "Don’t Allow" })
        let hit = alert.placedHit(node(button), at: CGPoint(x: button.frame.midX, y: button.frame.midY))
        #expect(OrientationCalibrator.frameRect(of: hit) == button.frame)
    }

    @Test("A display with an unknown rotation and no simctl answer gives the warning")
    func unknownRotation() async throws {
        let display = SimulatorDisplayTopologyProbe.display(from: [
            "displayId": 1, "primary": true, "nativeSize": [1206, 2622], "currentOrientation": "unknown",
        ])!
        let monitor = SimulatorDisplayTopologyMonitor(
            probe: { _ in .available(SimulatorDisplayTopology(displays: [display], deviceOrientation: nil)) }, environment: [:]
        )
        let alert = await PortraitAxesAlert.find(
            in: tree(location, width: 402, height: 874), native: iPhone, probe: { _ in nil },
            authoritative: CoreDeviceOrientation.provider(udid: "x", monitor: monitor, simctl: { nil })
        )
        #expect(alert?.calibration.advisory?.kind == .orientationCalibrationFallback)
    }

    @Test("Ordinary pages do not ask for the orientation")
    func orientationQueries() async {
        let button: Element = ("AXButton", "Done", CGRect(x: 300, y: 200, width: 80, height: 44))
        let pages: [[Element]] = [
            [("AXStaticText", "Title", CGRect(x: 60, y: 20, width: 200, height: 30)), button],
            [("AXStaticText", "0", CGRect(x: 350, y: 100, width: 12, height: 30)), button],
            [button],
        ]
        let queries = Counter()
        for page in pages {
            for portrait in [true, false] {
                _ = await find(page, iPhone, portrait: portrait, reported: .landscapeLeft, queries: queries)
            }
        }
        #expect(await queries.count == 0)
        _ = await find(location, iPhone, portrait: true, reported: .landscapeLeft, queries: queries)
        #expect(await queries.count == 1)
    }

    @Test("The open Duo: the reported side is used, whatever size the root has", arguments: [DisplayOrientation.landscapeLeft, .landscapeRight])
    func knownLandscape(side: DisplayOrientation) async throws {
        let elements = side == .landscapeLeft ? duoLeft : duoRight
        for root in [CGSize(width: 466, height: 678), CGSize(width: 951, height: 669)] {
            let roots = tree(elements, width: root.width, height: root.height)
            let (found, probes, queries) = await findKnown(roots, elements, side)
            let alert = try #require(found)
            #expect(probes == 1)
            #expect(queries == 0)
            #expect(alert.calibration.orientation == side)
            #expect(alert.calibration.advisory == nil)
            let placed = alert.placed(roots)[0]
            #expect(OrientationCalibrator.frameRect(of: placed) == CGRect(x: 0, y: 0, width: 951, height: 669))
            let button = try #require((placed["children"] as? [[String: Any]])?.first { $0["AXLabel"] as? String == "Don’t Allow" })
            let place = try #require(OrientationCalibrator.frameRect(of: button))
            // The alert looks the same on both sides.
            #expect(abs(place.minX - 331.67) < 0.1 && abs(place.minY - 415.67) < 0.1)
            #expect(place.size == CGSize(width: 288, height: 48))
            let touch = alert.calibration.probeCGPoint(CGPoint(x: place.midX, y: place.midY))
            #expect(elements.last?.frame.contains(touch) == true)
        }
    }

    @Test("The open Duo: a portrait screen and an ordinary landscape page get no hit-test")
    func knownOtherScreens() async {
        let page: [Element] = [
            ("AXStaticText", "Title", CGRect(x: 60, y: 20, width: 200, height: 30)),
            ("AXButton", "Done", CGRect(x: 300, y: 200, width: 80, height: 44)),
        ]
        for (elements, side) in [(duoLeft, DisplayOrientation.portrait), (duoLeft, .portraitUpsideDown), (page, .landscapeLeft)] {
            let (alert, probes, queries) = await findKnown(tree(elements, width: 466, height: 678), elements, side)
            #expect(alert == nil)
            #expect(probes == 0)
            #expect(queries == 0)
        }
    }

    @Test("The open Duo: a hit-test that does not find the button at the raw place leaves the tree as it is")
    func knownWithoutProof() async {
        let roots = tree(duoLeft, width: 466, height: 678)
        let (alert, probes, _) = await findKnown(roots, [], .landscapeLeft)
        #expect(alert == nil)
        #expect(probes == 1)
    }

    @Test("An input page with a keyboard on the portrait axes is not an alert", arguments: [false, true])
    func inputPage(isTurned: Bool) async {
        let editor = CGRect(x: 20, y: 94, width: 200, height: 36)
        var keyboard: [Element] = [
            ("AXButton", "Undo", CGRect(x: 520, y: 1078, width: 20, height: 40)),
            ("AXButton", "Redo", CGRect(x: 520, y: 1033, width: 20, height: 40)),
            ("AXButton", "8", CGRect(x: 688, y: 4, width: 32, height: 370)),
            ("AXButton", "9", CGRect(x: 688, y: 389, width: 32, height: 370)),
            ("AXButton", "00", CGRect(x: 688, y: 759, width: 32, height: 370)),
        ]
        if isTurned { keyboard = turned(keyboard, iPad) }
        var field = node(("AXTextField", "Amount", editor))
        field["traits"] = ["TextEntry", "IsEditing"]
        let page: [Element] = [
            ("AXStaticText", "$", CGRect(x: 5, y: 100, width: 12, height: 20)),
            ("AXButton", "Back", CGRect(x: 10, y: 32, width: 44, height: 44)),
        ]
        var root = tree(page, width: iPad.height, height: iPad.width)[0]
        root["children"] = [field] + page.map(node) + keyboard.map { key in
            var result = node(key)
            result["AXUniqueId"] = ["Undo": "assistantUndo", "Redo": "assistantRedo"][key.label]
            return result
        }
        let display = CGRect(x: 0, y: 0, width: iPad.height, height: iPad.width)
        var probes = 0
        let alert = await PortraitAxesAlert.find(in: [root], native: iPad, probe: { point in
            probes += 1
            return keyboard.first { $0.frame.contains(point) }.map(node)
        })
        #expect(alert == nil)
        #expect(probes == 0)
        #expect(LandscapeInputEditor.frame(in: [root], display: display) == editor)

        // The app stays in UI coordinates. Only its input view needs correction.
        let roots = alert?.placed([root]) ?? [root]
        #expect(LandscapeInputView(roots: roots, display: display)?.editor == editor)
        let side: DisplayOrientation = isTurned ? .landscapeRight : .landscapeLeft
        let app = [field] + page.map(node)
        let calibration = await AccessibilityFetcher.calibrate(
            info: roots as NSArray, native: iPad,
            probe: { point in
                let ui = side.framebufferToUI(point, native: iPad)
                return app.first { OrientationCalibrator.frameRect(of: $0)?.contains(ui) == true }
            }, logger: SimUseLogger(writeToStdErr: false))
        #expect(calibration.orientation == side)
        #expect(calibration.advisory == nil)
    }

    @Test("Undo and Redo side by side, or no field that is edited, is not such an input page")
    func otherInputPages() {
        func root(traits: [String], redo: CGRect) -> [String: Any] {
            var field = node(("AXTextField", "Amount", CGRect(x: 20, y: 94, width: 200, height: 36)))
            field["traits"] = traits
            var undo = node(("AXButton", "Undo", CGRect(x: 28, y: 510, width: 22, height: 49))), redo = node(("AXButton", "Redo", redo))
            undo["AXUniqueId"] = "assistantUndo"
            redo["AXUniqueId"] = "assistantRedo"
            var root = tree([], width: iPad.height, height: iPad.width)[0]
            root["children"] = [field, undo, redo]
            return root
        }
        let display = CGRect(x: 0, y: 0, width: iPad.height, height: iPad.width)
        let beside = CGRect(x: 74, y: 510, width: 22, height: 49), stacked = CGRect(x: 28, y: 570, width: 22, height: 49)
        #expect(LandscapeInputEditor.frame(in: [root(traits: ["IsEditing"], redo: beside)], display: display) == nil)
        #expect(LandscapeInputEditor.frame(in: [root(traits: [], redo: stacked)], display: display) == nil)
        #expect(LandscapeInputEditor.frame(in: [root(traits: ["IsEditing"], redo: stacked)], display: display) != nil)
    }

    @Test("Upright texts are not enough: the button must be at its raw frame")
    func hitTestDisagrees() async {
        let (alert, probes) = await find(location, iPhone, screen: [("AXButton", "Other", CGRect(x: 0, y: 0, width: 402, height: 874))])
        #expect(alert == nil)
        #expect(probes == 1)
    }

    @Test("When the order does not give the side, the device does, or a warning stays")
    func unknownSide() async throws {
        let beside = location + [("AXStaticText", "Footer", CGRect(x: 366, y: 307, width: 20, height: 260))]
        let guessed = try #require(await find(beside, iPhone).alert)
        #expect(guessed.calibration.advisory?.kind == .orientationCalibrationFallback)
        let reported = try #require(await find(beside, iPhone, reported: .landscapeLeft).alert)
        #expect(reported.calibration.orientation == .landscapeLeft)
        #expect(reported.calibration.advisory == nil)
    }

    @Test("A hit is moved when its raw frame contains the visible point too")
    func hitInBothFrames() async throws {
        let alert = try #require(await find(location, iPhone).alert)
        let point = alert.calibration.probeCGPoint(CGPoint(x: 334, y: 334))
        #expect(location[4].frame.contains(point))
        #expect(location[4].frame.contains(CGPoint(x: 334, y: 334)))
        let moved = OrientationCalibrator.frameRect(of: alert.placedHit(node(location[4]), at: point))
        #expect(moved == CGRect(x: 293, y: 310, width: 288, height: 48))

        // Another app can have a correct frame that contains both points.
        let other = node(("AXButton", "Other", CGRect(x: 300, y: 300, width: 60, height: 260)))
        #expect(OrientationCalibrator.frameRect(of: alert.placedHit(other, at: point)) == CGRect(x: 300, y: 300, width: 60, height: 260))
    }

    @Test("A hit with a correct frame is not moved")
    func correctHit() async throws {
        let alert = try #require(await find(location, iPhone).alert)
        let raw = CGPoint(x: 222, y: 437)
        let moved = OrientationCalibrator.frameRect(of: alert.placedHit(node(location[2]), at: raw))
        #expect(moved == CGRect(x: 293, y: 198, width: 288, height: 48))
        let correct = node(("AXButton", "Allow Once", CGRect(x: 293, y: 198, width: 288, height: 48)))
        #expect(OrientationCalibrator.frameRect(of: alert.placedHit(correct, at: raw)) == CGRect(x: 293, y: 198, width: 288, height: 48))
    }
}
