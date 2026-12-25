// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

private let iPhone = NativePortraitSize(width: 402, height: 874)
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
        let portrait = await find(location, iPhone, portrait: true)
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

    @Test("Upright texts on a real portrait screen stay as they are", arguments: [DisplayOrientation.portrait, .portraitUpsideDown, nil])
    func realPortrait(reported: DisplayOrientation?) async {
        let (alert, probes) = await find(location, iPhone, portrait: true, reported: reported)
        #expect(alert == nil)
        #expect(probes == 0)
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
