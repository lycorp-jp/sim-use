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

    @Test("The open Duo: an alert is turned", arguments: [DisplayOrientation.landscapeLeft, .landscapeRight])
    func knownLandscape(side: DisplayOrientation) async throws {
        let elements = side == .landscapeLeft ? duoLeft : duoRight
        let roots = tree(elements, width: 466, height: 678)
        let (found, probes, queries) = await findKnown(roots, elements, side)
        let alert = try #require(found)
        #expect(probes == 0)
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

    @Test("The open Duo: on the home screen the smallest button gives the proof, because widgets are not found")
    func knownHomeScreen() async throws {
        // Raw frames, landscape-left. Only the icons answer a hit-test, and the last widget is on the next page.
        let widgets: [Element] = [
            ("AXButton", "Calendar", CGRect(x: 52, y: 544, width: 184.67, height: 338)),
            ("AXButton", "News", CGRect(x: 640, y: 544, width: 576.67, height: 338)),
        ]
        let icons: [Element] = [
            ("AXButton", "Settings", CGRect(x: 346, y: 155, width: 86.67, height: 64)),
            ("AXButton", "Options", CGRect(x: 597, y: 23.67, width: 48, height: 48)),
        ]
        let roots = tree(widgets + icons, width: 466, height: 678)
        let (found, probes, _) = await findKnown(roots, icons, .landscapeLeft)
        let placed = try #require(found).placed(roots)[0]
        #expect(probes == 1)
        let settings = try #require((placed["children"] as? [[String: Any]])?.first { $0["AXLabel"] as? String == "Settings" })
        let place = try #require(OrientationCalibrator.frameRect(of: settings))
        // A tap at (763, 389) opened Settings.
        #expect(abs(place.midX - 764) < 1 && abs(place.midY - 389.33) < 1)
    }

    @Test("The open Duo: an element outside the screen stays outside", arguments: [
        (DisplayOrientation.landscapeLeft, CGRect(x: 69, y: 640, width: 338, height: 576.67), CGRect(x: 359, y: 700, width: 48, height: 48)),
        (.landscapeRight, CGRect(x: 544, y: -547.67, width: 338, height: 576.67), CGRect(x: 544, y: -79, width: 48, height: 48)),
    ])
    func knownOutsideTheScreen(side: DisplayOrientation, news: CGRect, outside: CGRect) async throws {
        let button: Element = ("AXButton", "Options", CGRect(x: 597, y: 23.67, width: 48, height: 48))
        // The widget has a small part on the screen in landscape-left.
        let elements: [Element] = [
            button,
            ("AXButton", "News", CGRect(x: 640, y: 544, width: 576.67, height: 338)),
            ("AXButton", "Next page", CGRect(x: 700, y: 544, width: 48, height: 48)),
        ]
        let roots = tree(elements, width: 466, height: 678)
        let alert = try #require(await findKnown(roots, [button], side).alert)
        let children = try #require(alert.placed(roots)[0]["children"] as? [[String: Any]])
        for (child, place) in zip(children.dropFirst(), [news, outside]) {
            let frame = try #require(OrientationCalibrator.frameRect(of: child))
            #expect(abs(frame.minX - place.minX) < 0.1 && abs(frame.minY - place.minY) < 0.1 && frame.size == place.size)
            let activation = try #require(child["activation_point"] as? [String: CGFloat])
            #expect(abs(activation["x"]! - frame.midX) < 0.1 && abs(activation["y"]! - frame.midY) < 0.1)
        }
    }

    /// Raw frames of the status bar, all that the tree has when an app was ended with its alert open.
    private let statusBar: [DisplayOrientation: [Element]] = [
        .landscapeLeft: [
            ("AXStaticText", "8:24", CGRect(x: 30.33, y: 29.67, width: 19.33, height: 36.33)),
            ("AXGenericElement", "Wi-Fi", CGRect(x: 70.67, y: 38.67, width: 13.33, height: 18.33)),
        ],
        .landscapeRight: [
            ("AXStaticText", "8:25", CGRect(x: 619.33, y: 885, width: 19.33, height: 36.33)),
            ("AXGenericElement", "Wi-Fi", CGRect(x: 585, y: 894, width: 13.33, height: 18.33)),
        ],
    ]

    @Test("The open Duo: with only the status bar, upright texts are enough, and the elements found later are turned", arguments: [DisplayOrientation.landscapeLeft, .landscapeRight])
    func knownStatusBarOnly(side: DisplayOrientation) async throws {
        let elements = try #require(statusBar[side])
        let roots = tree(elements, width: 466, height: 678)
        let (found, probes, queries) = await findKnown(roots, elements, side)
        let alert = try #require(found)
        #expect(probes == 0)
        #expect(queries == 0)
        let placed = alert.placed(roots)[0]
        #expect(OrientationCalibrator.frameRect(of: placed) == CGRect(x: 0, y: 0, width: 951, height: 669))
        let clock = try #require((placed["children"] as? [[String: Any]])?.first.flatMap(OrientationCalibrator.frameRect))
        #expect(clock.width > clock.height && abs(clock.midX - 903) < 1 && abs(clock.midY - 40) < 1)
        // The hit-tests find the alert. A frame near the centre can contain the visible point too.
        for (element, visible) in zip(side == .landscapeLeft ? duoLeft : duoRight, duoVisible) {
            let hit = alert.placedHit(node(element), at: CGPoint(x: element.frame.midX, y: element.frame.midY))
            let place = try #require(OrientationCalibrator.frameRect(of: hit))
            #expect(abs(place.minX - visible.minX) < 0.5 && abs(place.minY - visible.minY) < 0.5, "\(element.label)")
        }
        // An app behind it has turned already.
        let page = node(("AXGroup", "", CGRect(x: 0, y: 0, width: 951, height: 669)))
        #expect(OrientationCalibrator.frameRect(of: alert.placedHit(page, at: CGPoint(x: 334, y: 475))) == CGRect(x: 0, y: 0, width: 951, height: 669))
    }

    /// The alert of `duoLeft` and `duoRight` on the screen.
    private let duoVisible = [
        CGRect(x: 345.67, y: 177.33, width: 260, height: 20.33), CGRect(x: 345.67, y: 205.33, width: 260, height: 78),
        CGRect(x: 331.67, y: 303.67, width: 288, height: 48), CGRect(x: 331.67, y: 359.67, width: 288, height: 48),
        CGRect(x: 331.67, y: 415.67, width: 288, height: 48),
    ]

    @Test("The open Duo: no hit-test on a portrait screen, or when the root does not have the size of the closed screen")
    func knownOtherScreens() async {
        let sizes: [(CGSize, DisplayOrientation)] = [
            (CGSize(width: 466, height: 678), .portrait), (CGSize(width: 466, height: 678), .portraitUpsideDown),
            (CGSize(width: 669, height: 951), .landscapeLeft), (CGSize(width: 951, height: 669), .landscapeRight),
            // An app that is only for portrait has a root of nearly the same size, and its frames are correct.
            (CGSize(width: 469, height: 669), .landscapeLeft), (CGSize(width: 469, height: 669), .landscapeRight),
        ]
        for (size, side) in sizes {
            let (alert, probes, queries) = await findKnown(tree(duoLeft, width: size.width, height: size.height), duoLeft, side)
            #expect(alert == nil)
            #expect(probes == 0)
            #expect(queries == 0)
        }
    }

    @Test("The open Duo: the tree of Notification Center has only the icons behind it, and its clock gets the hits", arguments: [DisplayOrientation.landscapeLeft, .landscapeRight])
    func knownNotificationCenter(side: DisplayOrientation) async throws {
        let isLeft = side == .landscapeLeft
        let icons: [Element] = [
            ("AXButton", "Safari", CGRect(x: isLeft ? 316 : 289, y: isLeft ? 16 : 871, width: 64, height: 64)),
            ("AXButton", "Messages", CGRect(x: isLeft ? 380 : 225, y: isLeft ? 16 : 871, width: 64, height: 64)),
        ]
        let clock: Element = ("AXStaticText", "9:41", CGRect(x: isLeft ? 44 : 499, y: isLeft ? 316 : 310, width: 127, height: 325))
        let roots = tree(icons, width: 466, height: 678)
        var probes = 0
        let found = await PortraitAxesAlert.find(
            in: roots, native: NativePortraitSize(width: 466, height: 678),
            known: OrientationCalibration(orientation: side, native: duo, probesUsed: 0, advisory: nil),
            probe: { _ in
                probes += 1
                return node(clock)
            }
        )
        let alert = try #require(found)
        #expect(probes == 1)
        // On the clock, far outside, at an icon, and two points where the raw frame contains only the visible point.
        let points = [(475, 107), (100, 107), (903, 348), (550, 400), (100, 400)].map { CGPoint(x: $0.0, y: $0.1) }
        let places = Set(points.map { point in
            let hit = alert.placedHit(node(clock), at: alert.calibration.probeCGPoint(point))
            return OrientationCalibrator.frameRect(of: hit).map(NSStringFromRect) ?? ""
        })
        // One place, so the search adds the clock once.
        #expect(places.count == 1)
        let place = NSRectFromString(try #require(places.first))
        #expect(place.size == CGSize(width: 325, height: 127) && place.minX == 310 && abs(place.minY - 44) <= 1)
    }

    @Test("The open Duo: a wide text or another button at the button is no proof")
    func knownOtherHit() async {
        let icon: Element = ("AXButton", "Safari", CGRect(x: 316, y: 16, width: 64, height: 64))
        let others: [Element] = [
            ("AXStaticText", "9:41", CGRect(x: 310, y: 44, width: 325, height: 127)),
            ("AXStaticText", "1", CGRect(x: 340, y: 30, width: 8, height: 20)),
            ("AXButton", "Close", CGRect(x: 330, y: 20, width: 30, height: 60)),
        ]
        for other in others {
            let found = await PortraitAxesAlert.find(
                in: tree([icon], width: 466, height: 678), native: NativePortraitSize(width: 466, height: 678),
                known: OrientationCalibration(orientation: .landscapeLeft, native: duo, probesUsed: 0, advisory: nil),
                probe: { _ in node(other) }
            )
            #expect(found == nil)
        }
    }

    @Test("The open Duo: an element that only the visible point is in has turned already")
    func knownTurnedHit() async throws {
        let button: Element = ("AXButton", "Options", CGRect(x: 597, y: 23.67, width: 48, height: 48))
        let alert = try #require(await findKnown(tree([button], width: 466, height: 678), [button], .landscapeLeft).alert)
        let frame = CGRect(x: 100, y: 100, width: 80, height: 40)
        let hit = alert.placedHit(node(("AXButton", "Done", frame)), at: alert.calibration.probeCGPoint(CGPoint(x: 140, y: 120)))
        #expect(OrientationCalibrator.frameRect(of: hit) == frame)
    }

    @Test("The open Duo: without buttons and without upright texts, nothing is turned")
    func knownWithoutEvidence() async {
        let wide: [Element] = [("AXStaticText", "Title", CGRect(x: 60, y: 20, width: 200, height: 30))]
        let short: [Element] = [("AXStaticText", "1", CGRect(x: 60, y: 20, width: 8, height: 20))]
        for elements in [[], wide, short] {
            let (alert, probes, _) = await findKnown(tree(elements, width: 466, height: 678), elements, .landscapeLeft)
            #expect(alert == nil)
            #expect(probes == 0)
        }
    }

    @Test("The open Duo: a button that contains its visible point too proves nothing on that side")
    func knownAmbiguousButton() async {
        let button: [Element] = [("AXButton", "Don’t Allow", CGRect(x: 376, y: 256, width: 48, height: 288))]
        let roots = tree(button, width: 466, height: 678)
        let left = await findKnown(roots, button, .landscapeLeft), right = await findKnown(roots, button, .landscapeRight)
        #expect(left.probes == 1 && left.alert != nil)
        #expect(right.probes == 0 && right.alert == nil)
    }

    @Test("The open Duo: without texts, a hit-test that does not find the button at the raw place leaves the tree as it is")
    func knownWithoutProof() async {
        let roots = tree(duoLeft.filter { $0.role == "AXButton" }, width: 466, height: 678)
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
