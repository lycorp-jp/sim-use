// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import Darwin
@testable import DeviceInputProtocol
import Foundation
@testable import iOSDeviceBackend
import IOSAccessibility
import os
@testable import SimUse
@testable import SimUseCore
import Testing

/// The accessibility service of a device, on the other end of a socket pair.
private final class FakeDevice: @unchecked Sendable {
    enum Behaviour { case answers, closesAtFirstRequest, closesAfter(Int), isSilent, staysOpen }

    /// The label, the children and the frame of each element. Element 1 is the app.
    var elements: [UInt64: (label: Any, children: [UInt64])] = [:]
    /// The frames that a test gives. The others come from the number of the element.
    var frames: [UInt64: CGRect] = [:]
    /// Elements that give their frame, but are gone when all values are read.
    var gone: Set<UInt64> = []
    private let smallRequests = OSAllocatedUnfairLock(initialState: 0)
    /// The requests for one value of an element.
    var smallRequestCount: Int { smallRequests.withLock { $0 } }
    private let attributes = OSAllocatedUnfairLock(initialState: [Int]())
    /// The numbers of the attributes that were asked for with a separate request.
    var requestedAttributes: [Int] { attributes.withLock { $0 } }
    /// The element that the device gives as the app in front.
    var front: UInt64 = 1
    /// The app gives no frame and no children to so many first reads of it.
    var emptyReads = 0
    /// The web page has the elements from 100. 9000 is its container in the app.
    static func pid(_ id: UInt64) -> pid_t { (100..<9000).contains(id) ? 8 : 7 }
    /// The elements that an attribute with its number on the device gives.
    var guestAttributes: [Int: [UInt64: [UInt64]]] = [:]
    /// The other answers to such a request.
    var guestValues: [Int: [UInt64: NSObject]] = [:]
    /// Elements that are a text field in which a person writes.
    var editing: Set<UInt64> = []
    /// The element that a hit test finds. The point is in the axes of the screen in portrait.
    var hit: (CGPoint) -> UInt64? = { _ in 2 }
    /// Elements with an answer that is not a list of values.
    var malformed: Set<UInt64> = []
    private let log = OSAllocatedUnfairLock(initialState: [String]())
    /// The start and the end of each session.
    var sessions: [String] { log.withLock { $0 } }
    private let requests = OSAllocatedUnfairLock(initialState: 0)
    var requestCount: Int { requests.withLock { $0 } }

    static func element(_ id: UInt64) -> AXPTranslationObject {
        let element = AXPTranslationObject()!
        (element.pid, element.objectID) = (pid(id), id)
        return element
    }

    /// Returns the end of the Mac.
    func connect(_ behaviour: Behaviour = .answers) throws -> Int32 {
        var pair: [Int32] = [-1, -1]
        try #require(TranslatorArchive.isAvailable && socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let device = pair[1]
        Thread.detachNewThread { [self] in
            defer { close(device) }
            var requests = 0
            while let event = Self.receive(device) {
                switch event.selector {
                case "clientNeedsAccessibility:":
                    let needs = event.arguments.first.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSNumber.self, from: $0) }
                    log.withLock { $0.append(needs?.boolValue == true ? "start" : "end") }
                    if needs?.boolValue == false {
                        if case .staysOpen = behaviour { continue }
                        return
                    }
                    // The device also makes calls that it wants a reply to.
                    _ = Self.send(Self.call("hostShouldKnow:", [], identifier: 90, expectsReply: true), device)
                case "processDataFromHost:":
                    requests += 1
                    self.requests.withLock { $0 += 1 }
                    switch behaviour {
                    case .closesAtFirstRequest: return
                    case .closesAfter(let count) where requests > count: return
                    case .isSilent: continue
                    default: break
                    }
                    guard let answer = answer(event), Self.send(answer, device) else { return }
                default: break
                }
            }
        }
        return pair[0]
    }

    private func answer(_ event: DTXFraming.Event) -> Data? {
        let classes: [AnyClass] = [AXPTranslatorRequest.self, NSDictionary.self, NSArray.self, NSNumber.self, NSString.self, NSValue.self]
        guard let archive = event.arguments.first.flatMap({ try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSData.self, from: $0) }),
              let request = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: archive as Data) as? AXPTranslatorRequest
        else { return nil }
        let response = AXPTranslatorResponse()
        response.setValue(request.requestType, forKey: "associatedRequestType")
        if request.requestType == TranslatorArchive.RequestType.multipleAttributes.rawValue {
            let id = request.translation.objectID
            let isEmpty = id == 1 && emptyReads > 0
            if isEmpty { emptyReads -= 1 }
            let isSmall = (request.parameters["attributes"] as? [NSNumber])?.count == 1
            if isSmall { smallRequests.withLock { $0 += 1 } }
            let element = !isSmall && gone.contains(id) ? nil : elements[id]
            response.resultData = malformed.contains(id) ? "?" as NSString : element.map { element in
                [
                    21: NSValue(rect: isEmpty ? .zero : frames[id] ?? CGRect(x: 0, y: Double(id) * 50, width: 100, height: 40)), 45: id == 1 ? 1 : 2,
                    33: element.label, 8: isEmpty ? [] : element.children.map(Self.element), 27: true, 77: Self.pid(id) == 8 ? 1 << 17 : editing.contains(id) ? 1 << 18 | 1 << 21 : 1,
                ] as [NSNumber: Any] as NSDictionary
            }
        } else if request.requestType == TranslatorArchive.RequestType.attribute.rawValue {
            smallRequests.withLock { $0 += 1 }
            let number = (request.parameters["parameter"] as? NSNumber)?.intValue ?? 0
            attributes.withLock { $0.append(number) }
            let found = guestAttributes[number]?[request.translation.objectID]?.map(Self.element)
            let isOneElement = [WebPageCorrection.Attribute.container, EditingFieldReader.Attribute.firstResponder].contains(number)
            response.resultData = isOneElement ? found?.first : found as NSArray?
            if let value = guestValues[number]?[request.translation.objectID] as? NSValue { response.resultData = value }
        } else {
            let point = (request.parameters["point"] as? NSValue)?.pointValue ?? .zero
            response.resultData = (request.requestType == 4 ? front : hit(point)).map(Self.element)
        }
        guard let inner = try? NSKeyedArchiver.archivedData(withRootObject: response, requiringSecureCoding: false) else { return nil }
        return Self.call("processDataFromRemoteDevice:", [inner], identifier: 1, expectsReply: false)
    }

    private static func call(_ selector: String, _ arguments: [Any], identifier: UInt32, expectsReply: Bool) -> Data {
        try! DTXFraming.encodeRequest(selector: selector, arguments: arguments, identifier: identifier, expectsReply: expectsReply)
    }

    private static func send(_ data: Data, _ descriptor: Int32) -> Bool {
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        return data.withUnsafeBytes { write(descriptor, $0.baseAddress!, data.count) } == data.count
    }

    private static func receive(_ descriptor: Int32) -> DTXFraming.Event? {
        func read(_ count: Int) -> Data? {
            var data = Data(count: count)
            return data.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress!, count, MSG_WAITALL) } == count ? data : nil
        }
        while let header = read(DTXFraming.headerSize).flatMap(DTXFraming.Header.init(decoding:)), let payload = read(Int(header.length)) {
            // A reply to a call of the device is not a call.
            if !header.isReply { return try? DTXFraming.decodeEvent(payload) }
        }
        return nil
    }
}

@Suite("Read of a physical device with positions")
struct DeviceScreenReaderTests {
    private func labels(_ node: [String: Any]) -> [String] {
        [node["AXLabel"] as? String ?? "?"] + (node["children"] as? [[String: Any]] ?? []).flatMap(labels)
    }

    private func read(_ device: FakeDevice, at point: CGPoint? = nil, _ behaviours: FakeDevice.Behaviour...) async throws -> (tree: [String: Any], webPage: DeviceReadReport.WebPage?, reconnected: Bool) {
        var left = behaviours
        let (reading, reconnected) = try await DeviceScreenReader.tree(point: point, includeRaw: false) { _ in
            try device.connect(left.isEmpty ? .answers : left.removeFirst())
        }
        return (reading.tree, reading.webPage, reconnected)
    }

    private func screen(_ device: FakeDevice, state given: DeviceState? = nil, _ behaviour: FakeDevice.Behaviour = .answers) throws -> DeviceScreenReader.Screen {
        try DeviceScreenReader.Screen(state: given ?? state(), connect: { _ in try device.connect(behaviour) }, currentState: { _ in try state() })
    }

    // MARK: The tree

    @Test("each element comes once, below its parent and in order", .timeLimit(.minutes(1)))
    func tree() async throws {
        let device = FakeDevice()
        // More children than requests in flight. 3 is its own child, and 4 is also a child of 3.
        device.elements = [1: ("App", Array(2...20)), 2: ("2", [30, 31]), 3: ("3", [3, 4]), 30: ("30", []), 31: ("31", [])]
        for id in UInt64(4)...20 { device.elements[id] = ("\(id)", []) }
        let (tree, _, reconnected) = try await read(device)
        #expect(labels(tree) == ["App", "2", "30", "31", "3"] + (4...20).map(String.init))
        #expect(!reconnected)
        #expect(tree["type"] as? String == "Application")
        let first = try #require((tree["children"] as? [[String: Any]])?.first)
        #expect(first["frame"] as? [String: CGFloat] == ["x": 0, "y": 100, "width": 100, "height": 40])
        #expect(device.sessions == ["start", "end"])
    }

    @Test("an element that goes away during the read is left out", .timeLimit(.minutes(1)))
    func gone() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2, 3]), 3: ("3", [])]
        #expect(try await labels(read(device).tree) == ["App", "3"])
    }

    @Test("an app that gives no frame yet is read again", .timeLimit(.minutes(1)))
    func emptyApp() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("2", [])]
        device.emptyReads = 2
        #expect(try await labels(read(device).tree) == ["App", "2"])
    }

    @Test("an app that never gives a frame is an error, not an empty screen", .timeLimit(.minutes(1)))
    func emptyAppStays() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("2", [])]
        device.emptyReads = .max
        let error = await #expect(throws: DeviceReadError.self) { try await read(device) }
        #expect(error?.code == "device_read_failed")
        #expect(device.sessions == ["start", "end"])
    }

    @Test("ui does not give an empty screen as a success", .timeLimit(.minutes(1)))
    func appWithoutElements() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [])]
        let screen = try screen(device)
        // `wait` and the watch after an action read on: a page can be empty while it loads.
        let empty = try await screen.session { try await PhysicalScreen($0.snapshot()) }
        let error = try #require(throws: DeviceReadError.self) { try DescribeUI.checkHasElements(empty) }
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEnvelopeWriter.encodeError(error)) as? [String: Any])
        #expect(json["ok"] as? Bool == false)
        #expect(json["code"] as? String == "nothing_to_read")
        #expect((json["error"] as? String)?.contains("(App) gives no elements") == true)
        #expect((json["hint"] as? String)?.contains("sim-use screenshot") == true)

        device.elements = [1: ("App", [2]), 2: ("2", [])]
        let full = try await screen.session { try await PhysicalScreen($0.snapshot()) }
        #expect(throws: Never.self) { try DescribeUI.checkHasElements(full) }
    }

    @Test("a read at a point has only the element there", .timeLimit(.minutes(1)))
    func point() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("2", [])]
        #expect(try await labels(read(device, at: CGPoint(x: 1, y: 2)).tree) == ["2"])
    }

    @Test("the orientation is left out when the device reports two opposite ones", .timeLimit(.minutes(1)), arguments: [
        ("portrait", "portrait"), ("portraitUpsideDown", nil),
    ])
    func orientation(device orientation: String, reported: String?) async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("2", [])]
        // The display of the iPad is in portrait.
        let state = try state(display: "rot90", device: orientation, isPad: true)
        var found: DeviceState.Orientation?
        try await screen(device, state: state).session { found = try await $0.snapshot().orientation }
        #expect(found?.rawValue == reported)
    }

    @Test("the element at the chosen point comes from the same session as the tree", .timeLimit(.minutes(1)))
    func chosenPoint() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2, 3]), 2: ("2", [3]), 3: ("3", [])]
        func hit(_ choose: (DeviceScreenReader.Snapshot) throws -> CoordinatePair) async throws -> Data? {
            try await screen(device).session { try await $0.element(at: choose(try await $0.completeSnapshot())) }
        }
        let found = try await hit { snapshot in
            #expect(String(decoding: snapshot.elements, as: UTF8.self).contains("\"AXLabel\":\"3\""))
            return CoordinatePair(x: 1, y: 2)
        }
        let element = try JSONDecoder().decode(AccessibilityElement.self, from: try #require(found))
        #expect(element.AXLabel == "2")
        #expect(element.children?.isEmpty != false)
        #expect(device.sessions == ["start", "end"])

        // The error of the choice stays as it is, and also ends the session.
        await #expect(throws: CancellationError.self) { try await hit { _ in throw CancellationError() } }
        await #expect { try await hit { _ in CoordinatePair(x: 9999, y: 1) } } throws: { ($0 as? DeviceReadError)?.code == "point_off_screen" }
        #expect(device.sessions == ["start", "end", "start", "end", "start", "end"])
        // Nothing is there.
        device.elements[2] = nil
        #expect(try await hit { _ in CoordinatePair(x: 1, y: 2) } == nil)
    }

    // MARK: The field that gets the keys

    /// Element 2 of the app has the focus. 3 and 4 are not in the list of the app.
    private func editor(_ fields: Set<UInt64>) -> FakeDevice {
        typealias Attribute = EditingFieldReader.Attribute
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("Search", []), 3: ("Clear", []), 4: ("Field", [])]
        device.editing = fields
        device.guestAttributes = [Attribute.firstResponder: [1: [2]], Attribute.hiddenElements: [2: [3, 4]]]
        return device
    }

    @Test("the device names the field, also one that is hidden in another element", .timeLimit(.minutes(1)))
    func editingField() async throws {
        for (fields, name) in [([2], "Search"), ([4], "Field"), ([2, 4], "Search"), ([], nil), ([3, 4], nil)] as [(Set<UInt64>, String?)] {
            let device = editor(fields)
            let found = try await screen(device).session { try await $0.editingField() }
            #expect(try found.flatMap { try JSONDecoder().decode(AccessibilityElement.self, from: $0.element).AXLabel } == name)
            #expect(found?.app == (name == nil ? nil : 7))
            #expect(found?.identity == ["Search": 2, "Field": 4][name])
            #expect(device.sessions == ["start", "end"])
        }
        // No keyboard is open.
        let idle = editor([2])
        idle.guestAttributes = [:]
        #expect(try await screen(idle).session { try await $0.editingField() } == nil)
    }

    @Test("a field that shows only its placeholder is empty", .timeLimit(.minutes(1)))
    func emptyField() async throws {
        typealias Attribute = EditingFieldReader.Attribute
        let unknown = NSValue(range: NSRange(location: Int(Int32.max), length: 0))
        for (range, placeholder, isEmpty) in [
            (NSValue(range: NSRange(location: 0, length: 0)), 0, true), (NSValue(range: NSRange(location: 0, length: 3)), 0, false),
            (NSValue(range: NSRange(location: 40, length: 0)), 0, false), (unknown, 1, true), (unknown, 0, false),
        ] {
            let device = editor([2])
            device.guestValues = [Attribute.visibleTextRange: [2: range], Attribute.showsPlaceholder: [2: NSNumber(value: placeholder)]]
            #expect(try await screen(device).session { try await $0.editingField() }?.isEmpty == isEmpty)
        }
        #expect(try await screen(editor([2])).session { try await $0.editingField() }?.isEmpty == false)
    }

    // MARK: Windows that do not turn

    /// An iPad with a button of the app (2) and a keypad of three keys (3 to 5) in the window 51.
    /// `corner` is the corner of the interface that the window gives.
    private func keypad(_ size: CGSize, corner: CGPoint, keys: [CGRect]) -> FakeDevice {
        let device = FakeDevice()
        device.elements = [1: ("App", [2, 3, 4, 5]), 2: ("Add", []), 3: ("1", []), 4: ("2", []), 5: ("3", []), 50: ("", []), 51: ("", [])]
        device.frames = [
            1: CGRect(origin: .zero, size: size), 2: CGRect(x: 20, y: 138, width: 80, height: 32),
            50: CGRect(origin: .zero, size: size), 51: CGRect(x: 0, y: 0, width: 834, height: 1194),
        ]
        for (id, frame) in zip(UInt64(3)..., keys) { device.frames[id] = frame }
        device.guestAttributes = [
            TurnedWindowCorrection.Attribute.windows: [1: [50, 51]],
            WebPageCorrection.Attribute.allElements: [50: [2], 51: [3, 4, 5]],
        ]
        var corners: [UInt64: NSObject] = [2: NSValue(point: .zero), 50: NSValue(point: .zero)]
        for id: UInt64 in [3, 4, 5, 51] { corners[id] = NSValue(point: corner) }
        device.guestValues[TurnedWindowCorrection.Attribute.interfaceCorner] = corners
        let frames = device.frames
        device.hit = { point in (UInt64(3)...5).first { frames[$0]?.contains(point) == true } ?? 2 }
        return device
    }

    private func frames(_ snapshot: DeviceScreenReader.Snapshot) throws -> [String: CGRect] {
        let app = try #require(try JSONDecoder().decode([AccessibilityElement].self, from: snapshot.elements).first)
        return Dictionary(uniqueKeysWithValues: (app.children ?? []).map { ($0.AXLabel ?? "", frame($0)) })
    }

    private func frame(_ element: AccessibilityElement) -> CGRect {
        element.frame.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? .null
    }

    private static let landscape = CGSize(width: 1194, height: 834)
    /// Three keys of the Playground as an iPad reports them, and the places that UIKit gives.
    private static let keysRight = [CGRect(x: 144, y: 4, width: 32, height: 390), CGRect(x: 144, y: 402, width: 32, height: 390), CGRect(x: 144, y: 800, width: 32, height: 390)]
    private static let keysLeft = [CGRect(x: 658, y: 800, width: 32, height: 390), CGRect(x: 658, y: 402, width: 32, height: 390), CGRect(x: 658, y: 4, width: 32, height: 390)]
    private static let placesSideways = [CGRect(x: 4, y: 658, width: 390, height: 32), CGRect(x: 402, y: 658, width: 390, height: 32), CGRect(x: 800, y: 658, width: 390, height: 32)]
    private static let keysDown = [CGRect(x: 560, y: 144, width: 270, height: 32), CGRect(x: 282, y: 144, width: 270, height: 32), CGRect(x: 4, y: 144, width: 270, height: 32)]
    private static let placesDown = [CGRect(x: 4, y: 1018, width: 270, height: 32), CGRect(x: 282, y: 1018, width: 270, height: 32), CGRect(x: 560, y: 1018, width: 270, height: 32)]

    @Test("the keys of a keyboard whose window does not turn are at their places", .timeLimit(.minutes(1)), arguments: [
        ("rot0", "landscapeLeft", landscape, CGPoint(x: 834, y: 0), keysRight, placesSideways),
        ("rot180", "landscapeRight", landscape, CGPoint(x: 0, y: 1194), keysLeft, placesSideways),
        ("rot270", "portraitUpsideDown", CGSize(width: 834, height: 1194), CGPoint(x: 834, y: 1194), keysDown, placesDown),
    ])
    func turnedKeyboard(display: String, orientation: String, size: CGSize, corner: CGPoint, keys: [CGRect], places: [CGRect]) async throws {
        let device = keypad(size, corner: corner, keys: keys)
        try await screen(device, state: state(display: display, device: orientation, isPad: true)).session { session in
            let found = try await frames(session.snapshot())
            let add = CGRect(x: 20, y: 138, width: 80, height: 32)
            #expect(found["Add"] == add)
            #expect(["1", "2", "3"].map { found[$0] } == places)
            // The windows, the corner of two, the elements of one, and the containers of web pages.
            #expect(device.requestedAttributes.count == 5)

            func hit(_ place: CGRect) async throws -> AccessibilityElement {
                let data = try await session.element(at: CoordinatePair(x: place.midX, y: place.midY))
                return try JSONDecoder().decode(AccessibilityElement.self, from: #require(data))
            }
            let key = try await hit(places[2])
            #expect(key.AXLabel == "3")
            #expect(frame(key) == places[2])
            #expect(try await frame(hit(add)) == add)
        }
    }

    enum Untouched: CaseIterable { case turnedWithTheScreen, elsewhere, smallWindow, smallerScale }

    @Test("a window that is not proved to have other axes stays as the device gives it", .timeLimit(.minutes(1)), arguments: Untouched.allCases)
    func otherWindows(_ kind: Untouched) async throws {
        let corner = switch kind {
        case .turnedWithTheScreen: CGPoint.zero
        // The second app of a split screen.
        case .elsewhere: CGPoint(x: 600, y: 0)
        case .smallWindow, .smallerScale: CGPoint(x: 834, y: 0)
        }
        let device = keypad(Self.landscape, corner: corner, keys: Self.keysRight)
        if kind == .smallWindow { device.frames[51] = CGRect(x: 0, y: 0, width: 594, height: 834) }
        if kind == .smallerScale {
            // An iPad app in a window of its own. The corner and the size are those of a full screen, but
            // iPadOS shows the app smaller, so only the hit tests tell. They find something else or nothing.
            let shown = Self.keysRight.map { CGRect(x: $0.minX * 0.86 + 49, y: $0.minY * 0.86 + 84, width: $0.width * 0.86, height: $0.height * 0.86) }
            device.hit = { point in shown.firstIndex { $0.contains(point) }.map { UInt64(3 + $0) } }
        }
        let found = try await screen(device, state: state(display: "rot0", device: "landscapeLeft", isPad: true)).session { try await frames($0.snapshot()) }
        #expect(["1", "2", "3"].map { found[$0] } == Self.keysRight)
    }

    @Test("a screen in portrait costs no request for the windows", .timeLimit(.minutes(1)))
    func portraitWindows() async throws {
        let device = keypad(CGSize(width: 834, height: 1194), corner: .zero, keys: Self.placesDown)
        let found = try await screen(device, state: state(display: "rot90", device: "portrait", isPad: true)).session { try await frames($0.snapshot()) }
        #expect(["1", "2", "3"].map { found[$0] } == Self.placesDown)
        #expect(!device.requestedAttributes.contains(TurnedWindowCorrection.Attribute.windows))
    }

    @Test("the list of the device is the answer also in landscape when the connection ends in the correction of a web page", .timeLimit(.minutes(1)))
    func webPageWithoutAnswerInLandscape() async throws {
        let device = webApp(CGRect(x: 0, y: 110, width: 1194, height: 690), rows: 0..<15)
        device.frames[1] = CGRect(origin: .zero, size: Self.landscape)
        let landscape = try state(display: "rot0", device: "landscapeLeft", isPad: true)
        let snapshot = try await screen(device, state: landscape, .closesAfter(20)).session { try await $0.snapshot() }
        #expect(snapshot.report.webPage == .init(isComplete: false))
        #expect(try Set(frames(snapshot).keys) == Set(rows(0...5)).subtracting(["App"]))
        #expect(!device.requestedAttributes.contains(TurnedWindowCorrection.Attribute.windows))
    }

    // MARK: Web pages

    /// An app with a web view at `frame`. Row N of the page has a text and a link,
    /// N * 100 points from its top, 20 and 240 points from its left side. The device
    /// lists the elements in a rectangle of the same size at the corner of the screen.
    private func webApp(_ frame: CGRect, rows: Range<Int> = -5..<15) -> FakeDevice {
        let device = FakeDevice()
        let page: [CGPoint] = rows.flatMap { row in [20.0, 240].map { CGPoint(x: frame.minX + $0, y: frame.minY + Double(row) * 100) } }
        let listed = CGRect(origin: .zero, size: frame.size)
        var children: [UInt64] = [2]
        for (index, origin) in page.enumerated() {
            let (id, place) = (UInt64(100 + index), CGRect(origin: origin, size: CGSize(width: 60, height: 20)))
            device.elements[id] = ("\(index % 2 == 0 ? "Text" : "Link") \(rows.lowerBound + index / 2)", [])
            device.frames[id] = place
            device.guestAttributes[2011, default: [:]][id] = [9000]
            if listed.intersects(place) { children.append(id) }
        }
        device.elements[1] = ("App", children)
        device.elements[2] = ("Title", [])
        device.elements[9000] = ("", [])
        device.frames[1] = CGRect(x: 0, y: 0, width: 430, height: 932)
        device.frames[2] = CGRect(x: 0, y: 60, width: 100, height: 20)
        device.frames[9000] = frame
        device.guestAttributes[2095] = [9000: (0..<page.count).map { UInt64(100 + $0) }]
        device.guestAttributes[5061] = [1: [9000]]
        return device
    }

    private func rows(_ rows: ClosedRange<Int>) -> [String] { ["App", "Title"] + rows.flatMap { ["Text \($0)", "Link \($0)"] } }

    @Test("a web page has the elements that are inside its view", .timeLimit(.minutes(1)), arguments: [
        // Below a bar, in the lower part, at the right side, and with nothing in the rectangle of the device.
        (CGRect(x: 0, y: 110, width: 430, height: 790), 0...7, 2, 2),
        (CGRect(x: 0, y: 250, width: 430, height: 500), 0...4, 4, 4),
        (CGRect(x: 100, y: 50, width: 330, height: 850), 0...8, 10, 0),
        (CGRect(x: 0, y: 632, width: 430, height: 300), 0...2, 6, 0),
    ])
    func webPage(frame: CGRect, visible: ClosedRange<Int>, added: Int, removed: Int) async throws {
        let (tree, report, _) = try await read(webApp(frame, rows: removed == 0 ? 0..<15 : -5..<15))
        #expect(Set(labels(tree)) == Set(rows(visible)))
        #expect(labels(tree).count == rows(visible).count)
        #expect(report == .init(added: added, removed: removed))
    }

    /// The device can fail while it collects all elements of a large page.
    @Test("a web page at the corner of the screen stays as the device lists it, without a request for all elements", .timeLimit(.minutes(1)))
    func webPageAtCorner() async throws {
        let device = webApp(CGRect(x: 0, y: 0, width: 430, height: 900))
        device.guestAttributes[2095] = nil
        let (tree, report, _) = try await read(device)
        #expect(labels(tree) == rows(0...8))
        #expect(report == nil)
        #expect(device.requestedAttributes == [2011, 2011, 5061])
    }

    /// The view at the corner has the rows from 0 to 6, the other one those from 7 to 14.
    @Test("a web view beside one at the corner is corrected, in each order of the list", .timeLimit(.minutes(1)), arguments: [
        ([100, 101, 114, 115], true), ([114, 115, 100, 101], true), ([100, 114, 115, 101], true), ([114, 100, 101, 115], true),
        ([100, 101, 114, 115], false), ([114, 115, 100, 101], false),
    ])
    func webPageBesideCorner(listed: [UInt64], hasContainers: Bool) async throws {
        let device = webApp(CGRect(x: 0, y: 0, width: 200, height: 800), rows: 0..<15)
        (device.elements[9001], device.frames[9001]) = (("", []), CGRect(x: 200, y: 110, width: 230, height: 790))
        for id in UInt64(100)..<130 {
            // The first two elements of the second view are above it.
            let column = id < 114 ? 10.0 : 210, y = id < 114 ? Double(id - 100) * 50 : Double(id - 114) * 50 + 20
            device.frames[id] = CGRect(x: column, y: y, width: 60, height: 20)
            if id >= 114 { device.guestAttributes[2011]?[id] = [9001] }
        }
        device.guestAttributes[2095] = [9000: Array(100..<114), 9001: Array(114..<130)]
        device.guestAttributes[5061] = hasContainers ? [1: [9000, 9001]] : nil
        device.elements[1]?.children = [2] + listed
        let (tree, report, _) = try await read(device)
        let first = listed.filter { $0 < 114 }, second = UInt64(116)..<130
        #expect(Set(labels(tree)) == Set(["App", "Title"] + (first + second).compactMap { device.elements[$0]?.label as? String }))
        #expect(report == .init(added: 14, removed: 2))
    }

    @Test("when the view of the last element is not known, all elements of the page are read", .timeLimit(.minutes(1)))
    func webPageAtCornerWithUnknownLastElement() async throws {
        let device = webApp(CGRect(x: 0, y: 0, width: 430, height: 900))
        let last = try #require(device.elements[1]?.children.last)
        device.guestAttributes[2011]?[last] = nil
        let (tree, report, _) = try await read(device)
        #expect(labels(tree) == rows(0...8))
        #expect(report == nil)
        #expect(device.requestedAttributes == [2011, 2011, 2095, 5061])
    }

    @Test("a screen without a web page costs one more request", .timeLimit(.minutes(1)))
    func noWebPage() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2, 3]), 2: ("2", []), 3: ("3", [])]
        #expect(try await read(device).webPage == nil)
        #expect(device.requestCount == 5)
    }

    @Test("a long page costs few requests", .timeLimit(.minutes(1)), arguments: [
        (CGRect(x: 0, y: 110, width: 430, height: 790), 0...7), (CGRect(x: 0, y: 632, width: 430, height: 300), 0...2),
    ])
    func longWebPage(frame: CGRect, visible: ClosedRange<Int>) async throws {
        let device = webApp(frame, rows: -600..<600)
        // A bar at the bottom of the view, which comes last in the page.
        device.frames[100 + 2399] = CGRect(x: 0, y: frame.maxY - 30, width: 430, height: 30)
        let (tree, report, _) = try await read(device)
        #expect(Set(labels(tree)) == Set(rows(visible) + ["Link 599"]))
        #expect(report?.isComplete == true)
        #expect(device.requestCount < 120)
    }

    @Test("the elements after a wide horizontal scroll view are found", .timeLimit(.minutes(1)))
    func webPageWithCarousel() async throws {
        let frame = CGRect(x: 0, y: 110, width: 430, height: 790)
        let device = webApp(frame, rows: 0..<300)
        // The rows from 2 to 41 are beside the screen, and row 42 is below them.
        for id in UInt64(104)..<184 { device.frames[id] = CGRect(x: 500, y: 330, width: 60, height: 20) }
        for id in UInt64(184)..<186 { device.frames[id] = CGRect(x: 20, y: 400, width: 60, height: 20) }
        let (tree, report, _) = try await read(device)
        #expect(Set(labels(tree)) == Set(rows(0...1) + ["Text 42", "Link 42"]))
        #expect(report?.isComplete == true)
    }

    @Test("two web views are both corrected, and the report has the sum", .timeLimit(.minutes(1)))
    func twoWebPages() async throws {
        // The rows from 0 to 7 are in the first view, those from 8 to 14 in the second one.
        let device = webApp(CGRect(x: 0, y: 110, width: 430, height: 400), rows: 0..<15)
        device.elements[9001] = ("", [])
        device.frames[9001] = CGRect(x: 0, y: 510, width: 430, height: 400)
        for id in UInt64(116)..<130 {
            device.guestAttributes[2011]?[id] = [9001]
            device.frames[id] = CGRect(x: 20, y: 410 + Double(id - 116) * 50, width: 60, height: 20)
        }
        device.guestAttributes[2095] = [9000: Array(100..<116), 9001: Array(116..<130)]
        // The device also lists two elements above the second view.
        device.elements[1]?.children += [116, 117]
        let (tree, report, _) = try await read(device)
        // The frames of the second view start at 410, 50 points apart.
        let second = (118..<126).map { "\($0 % 2 == 0 ? "Text" : "Link") \(($0 - 100) / 2)" }
        #expect(Set(labels(tree)) == Set(rows(0...3) + second))
        #expect(report == .init(added: 2 + 8, removed: 2))
    }

    @Test("a page that is not listed is found on a screen without a native element", .timeLimit(.minutes(1)))
    func unlistedWebPageAlone() async throws {
        let device = webApp(CGRect(x: 0, y: 632, width: 430, height: 300), rows: 0..<15)
        device.elements[1]?.children = []
        let (tree, report, _) = try await read(device)
        #expect(Set(labels(tree)) == Set(rows(0...2)).subtracting(["Title"]))
        #expect(report == .init(added: 6))
    }

    @Test("each page that is not listed is found, also below a native element and beside a listed page", .timeLimit(.minutes(1)), arguments: [true, false])
    func webPagesSideBySide(isFirstListed: Bool) async throws {
        // The view at the left has the rows from 0 to 6, that at the right those from 7 to 14.
        let device = webApp(CGRect(x: 0, y: 110, width: 200, height: 800), rows: 0..<15)
        (device.elements[9001], device.frames[9001]) = (("", []), CGRect(x: 200, y: 110, width: 230, height: 800))
        for id in UInt64(100)..<130 {
            let column = id < 114 ? 10.0 : 210, index = Double(id < 114 ? id - 100 : id - 114)
            device.frames[id] = CGRect(x: column, y: 110 + index * 50, width: 60, height: 20)
            if id >= 114 { device.guestAttributes[2011]?[id] = [9001] }
        }
        device.guestAttributes[2095] = [9000: Array(100..<114), 9001: Array(114..<130)]
        device.guestAttributes[5061] = [1: [9000, 9001]]
        device.elements[1]?.children = isFirstListed ? [2, 3, 100, 101] : [2, 3]
        // A button floats above the page at the right.
        (device.elements[3], device.frames[3]) = (("Button", []), CGRect(x: 300, y: 700, width: 60, height: 60))
        let (tree, report, _) = try await read(device)
        #expect(Set(labels(tree)) == Set(rows(0...14) + ["Button"]))
        #expect(report == .init(added: isFirstListed ? 28 : 30))
    }

    @Test("an element that goes away before it is read is not counted, and the page is not complete", .timeLimit(.minutes(1)))
    func addedElementGone() async throws {
        let device = webApp(CGRect(x: 0, y: 632, width: 430, height: 300), rows: 0..<15)
        device.gone = [100, 103]
        let (tree, report, _) = try await read(device)
        #expect(Set(labels(tree)) == Set(rows(0...2)).subtracting(["Text 0", "Link 1"]))
        #expect(report == .init(added: 4, isComplete: false))
    }

    /// The one that is missing can have the same name, so the choice is not safe.
    @Test("no element is chosen from a page that is not complete", .timeLimit(.minutes(1)))
    func chosenFromIncompletePage() async throws {
        let device = webApp(CGRect(x: 0, y: 632, width: 430, height: 300), rows: 0..<15)
        device.elements[101] = ("Delete", [])
        device.elements[103] = ("Delete", [])
        var offered: [Int] = []
        func choose() async throws {
            try await screen(device).session {
                let snapshot = try await $0.completeSnapshot()
                offered.append(String(decoding: snapshot.elements, as: UTF8.self).components(separatedBy: "\"Delete\"").count - 1)
            }
        }
        try await choose()
        #expect(offered == [2])

        device.gone = [103]
        await #expect { try await choose() } throws: { ($0 as? DeviceReadError)?.code == "web_page_incomplete" }
        #expect(offered == [2])
        #expect(device.sessions == ["start", "end", "start", "end"])
    }

    @Test("a page that is not listed is found also when its first element went away", .timeLimit(.minutes(1)))
    func unlistedWebPageWithoutFirstElement() async throws {
        let device = webApp(CGRect(x: 0, y: 632, width: 430, height: 300), rows: 0..<15)
        device.elements[100] = nil
        let (tree, report, _) = try await read(device)
        #expect(Set(labels(tree)) == Set(rows(0...2)).subtracting(["Text 0"]))
        #expect(report == .init(added: 5, isComplete: false))
        // No element answers, so nothing tells whether this is a page.
        for id in UInt64(100)..<130 { device.elements[id] = nil }
        #expect(try await read(device).webPage == .init(isComplete: false))
    }

    @Test("a page with an element that does not answer the search is not complete", .timeLimit(.minutes(1)))
    func searchWithoutAnswer() async throws {
        let device = webApp(CGRect(x: 0, y: 632, width: 430, height: 300), rows: -600..<600)
        // The first element that the search asks for. It is far from the view.
        device.elements[100 + 2399 / 2] = nil
        device.elements[1]?.children = [2]
        let report = try await read(device).webPage
        #expect(report?.isComplete == false)
    }

    @Test("web pages with too many visible elements are reported as not complete", .timeLimit(.minutes(1)), arguments: [1, 2])
    func fullWebPage(views: Int) async throws {
        let device = webApp(CGRect(x: 0, y: 110, width: 430, height: 790), rows: 0..<300)
        for id in UInt64(116)..<700 { device.frames[id] = CGRect(x: 0, y: 850, width: 10, height: 10) }
        if views == 2 {
            // Each view has less elements than the limit, but both together have more.
            (device.elements[9001], device.frames[9001]) = (("", []), device.frames[9000]!)
            for id in UInt64(400)..<700 { device.guestAttributes[2011]?[id] = [9001] }
            device.guestAttributes[2095] = [9000: Array(100..<400), 9001: Array(400..<700)]
            device.elements[1]?.children.append(400)
        }
        let report = try #require(try await read(device).webPage)
        #expect(!report.isComplete)
        // Those that were found before the limit are in the result.
        #expect(report.added > 300)
        #expect(device.smallRequestCount == WebPageCorrection.limit)
    }

    @Test("a page without a known place stays as the device lists it, and is reported as not complete", .timeLimit(.minutes(1)))
    func unplacedWebPage() async throws {
        let device = webApp(CGRect(x: 0, y: 110, width: 430, height: 790), rows: 0..<15)
        // The connection ends in the middle of the correction.
        let stopped = try await read(device, .closesAfter(20))
        #expect(stopped.webPage == .init(isComplete: false))
        #expect(labels(stopped.tree) == rows(0...6))
        // The app also gives the view of the page.
        device.guestAttributes[2011] = nil
        #expect(try await read(device).webPage == .init(added: 2))
        device.guestAttributes[5061] = nil
        let unplaced = try await read(device)
        #expect(unplaced.webPage == .init(isComplete: false))
        #expect(labels(unplaced.tree) == rows(0...6))
        // The place is known, but not the elements.
        let empty = webApp(CGRect(x: 0, y: 110, width: 430, height: 790), rows: 0..<15)
        empty.guestAttributes[2095] = nil
        #expect(try await read(empty).webPage == .init(isComplete: false))
    }

    // MARK: Failures

    @Test("a connection that closes before the first answer is opened again, one time", .timeLimit(.minutes(1)))
    func reconnect() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [])]
        #expect(try await read(device, .closesAtFirstRequest).reconnected)
        await #expect(throws: DeviceScreenReader.Unavailable.self) { try await read(device, .closesAtFirstRequest, .closesAtFirstRequest) }
    }

    @Test("a device that fails gives an error to a touch, and does not make the older channel necessary", .timeLimit(.minutes(1)))
    func faultBeforeTouch() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [])]
        var ends: [FakeDevice.Behaviour] = [.closesAtFirstRequest, .closesAtFirstRequest]
        await #expect {
            try await DeviceScreenReader.beforeTouch {
                try await DeviceScreenReader.Screen(state: state(), connect: { _ in try device.connect(ends.removeFirst()) }, currentState: { _ in try state() }).session { _ in }
            }
        } throws: { ($0 as? DeviceReadError)?.code == "device_unreadable" }
        #expect(ends.isEmpty)
        await #expect {
            try await DeviceScreenReader.beforeTouch { throw DeviceScreenReader.Unavailable(didNotStart: TranslatorSessionError.noAnswer) }
        } throws: {
            let error = $0 as? DeviceReadError
            return error?.code == "device_service_stuck" && error?.hint?.hasPrefix("Open the app that was in front before") == true
        }
        // A version or a Mac without the read is not a failure of the device.
        await #expect(throws: DeviceScreenReader.Unavailable.self) {
            try await DeviceScreenReader.beforeTouch { try DeviceScreenReader.check(state(version: "18.5"), acceptsAnyVersion: false) }
        }
    }

    @Test("a read that stops in the middle fails, and is not tried again", .timeLimit(.minutes(1)))
    func stopped() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2, 3]), 2: ("2", []), 3: ("3", [])]
        await #expect { try await read(device, .closesAfter(2)) } throws: { ($0 as? DeviceReadError)?.code == "device_read_failed" }
    }

    @Test("a device that does not answer ends the wait, and is told that the session ends", .timeLimit(.minutes(1)))
    func silent() async throws {
        let device = FakeDevice()
        let session = try TranslatorSession(descriptor: device.connect(.isSilent), answerTime: .milliseconds(200))
        try session.start()
        await #expect(throws: TranslatorSessionError.noAnswer) { try await session.frontmostApplication() }
        await session.finish()
        #expect(device.sessions == ["start", "end"])
    }

    /// The device never closes the connection, so without its own limit `finish`
    /// does not return and the time limit ends the test. How long `finish` takes
    /// is not a check: on a busy machine a resumed task can wait for seconds.
    @Test("the end of a session does not wait for ever for a device that keeps the connection", .timeLimit(.minutes(1)))
    func staysOpen() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [])]
        let session = try TranslatorSession(descriptor: device.connect(.staysOpen), closeTime: .milliseconds(200))
        try session.start()
        #expect(try await session.frontmostApplication() != nil)
        let time = await ContinuousClock().measure { await session.finish() }
        // The device gets this time to end its work.
        #expect(time >= .milliseconds(200), "\(time)")
        #expect(device.sessions == ["start", "end"])
    }

    @Test("the end of a session with a limit has the same limit, and still tells the device", .timeLimit(.minutes(1)))
    func staysOpenWithLimit() async throws {
        let device = FakeDevice()
        let session = try TranslatorSession(
            descriptor: device.connect(.staysOpen), until: .now + .milliseconds(200), closeTime: .seconds(300))
        try session.start()
        let time = await ContinuousClock().measure { await session.finish() }
        #expect(time < .seconds(30), "\(time)")
        #expect(device.sessions == ["start", "end"])
    }

    @Test("an answer that is not a list of values stops the read, which is not tried again", .timeLimit(.minutes(1)))
    func malformed() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2, 3]), 2: ("2", [])]
        device.malformed = [3]
        await #expect { try await read(device) } throws: { ($0 as? DeviceReadError)?.code == "device_read_failed" }
        #expect(device.sessions == ["start", "end"])
    }

    // MARK: Values

    @objc(SimUseTestStranger) private final class Stranger: NSObject, NSCoding {
        nonisolated(unsafe) static var isMade = false
        override init() {}
        init?(coder: NSCoder) { Self.isMade = true }
        func encode(with coder: NSCoder) {}
    }

    @Test("a position that is not finite is the same as no position", arguments: [
        CGRect.null, CGRect(x: 1, y: 1, width: CGFloat.nan, height: 1), CGRect(x: 0, y: -CGFloat.infinity, width: 1, height: 1),
    ])
    func infiniteFrame(frame: CGRect) {
        func element(_ values: ElementValues.Values) -> NSDictionary {
            ElementValues.dictionary(values, pid: 7, activationPoint: true, includeRaw: true) as NSDictionary
        }
        let found = element([.frame: NSValue(rect: frame), .activationPoint: NSValue(point: CGPoint(x: CGFloat.infinity, y: 1))])
        #expect(JSONSerialization.isValidJSONObject(found))
        // Nothing after this step can see a difference from an element that gives no position.
        #expect(found == element([:]))
    }

    @Test("an archive that cannot be read is an error")
    func brokenArchive() throws {
        try #require(TranslatorArchive.isAvailable)
        #expect(throws: (any Error).self) { try TranslatorArchive.answer(Data("?".utf8)) }
        // A property list without the parts of an archive.
        let list = try PropertyListSerialization.data(fromPropertyList: ["a": 1], format: .binary, options: 0)
        #expect(throws: (any Error).self) { try TranslatorArchive.answer(list) }
    }

    @Test("a value of an unknown class is not made, and the other values stay")
    func unknownClass() throws {
        try #require(TranslatorArchive.isAvailable)
        let response = AXPTranslatorResponse()
        response.setValue(5, forKey: "associatedRequestType")
        response.resultData = [33: "Save", 53: Stranger(), 23: URL(string: "https://example.com")!] as [NSNumber: Any] as NSDictionary
        let archive = try NSKeyedArchiver.archivedData(withRootObject: response, requiringSecureCoding: false)
        let values = try #require(TranslatorArchive.answer(archive)?.result as? [NSNumber: Any])
        #expect(values[33] as? String == "Save")
        #expect(values[23] is URL)
        #expect(!Stranger.isMade)
    }

    // MARK: When it is used

    private func state(version: String = "27.2.1", transport: String = "wired", locked: Bool = false, display: String = "rot0", device: String = "portrait", isPad: Bool = false) throws -> DeviceState {
        try DeviceState(
            details: Data(#"{"result":{"properties":{"connection":{"transportType":"\#(transport)"},"hardware":{"deviceType":"\#(isPad ? "iPad" : "iPhone")"},"software":{"osVersionNumber":{"stringValue":"\#(version)"}}}}}"#.utf8),
            displays: Data(#"{"result":{"displays":[{"primary":true,"bounds":[[0,0],\#(isPad ? "[2388,1668]" : "[1290,2796]")],"pointScale":\#(isPad ? 2 : 3),"currentOrientation":"\#(display)"}],"orientation":{"currentDeviceNonFlatOrientation":"\#(device)","currentDeviceOrientationLocked":false}}}"#.utf8),
            lockState: Data(#"{"result":{"passcodeRequired":\#(locked)}}"#.utf8))
    }

    @Test("a verified version is read with positions, another only on request")
    func versions() throws {
        for version in ["26.7.4", "27.2.1"] { try DeviceScreenReader.check(state(version: version), acceptsAnyVersion: false) }
        for version in ["18.5", "28.0"] {
            #expect { try DeviceScreenReader.check(state(version: version), acceptsAnyVersion: false) } throws: {
                ($0 as? DeviceScreenReader.Unavailable)?.reason.contains(version) == true
            }
            try DeviceScreenReader.check(state(version: version), acceptsAnyVersion: true)
        }
    }

    @Test("a locked device and one without a cable are not read at all")
    func refused() throws {
        func code(_ state: DeviceState) -> String? {
            do { try DeviceScreenReader.check(state, acceptsAnyVersion: false); return nil } catch { return (error as? DeviceReadError)?.code }
        }
        // Also when the older read would be used.
        #expect(try code(state(version: "18.5", locked: true)) == "device_locked")
        #expect(try code(state(transport: "localNetwork")) == "device_not_wired")
    }

    @Test("a point goes to the axes of the screen in portrait", arguments: [
        ("rot0", "portrait", false, 10.0, 20.0), ("rot180", "portraitUpsideDown", false, 420, 912),
        ("rot90", "landscapeRight", false, 20, 922), ("rot270", "landscapeLeft", false, 410, 10),
        ("rot90", "portrait", true, 10, 20), ("rot270", "portraitUpsideDown", true, 824, 1174),
        ("rot0", "landscapeLeft", true, 814, 10), ("rot180", "landscapeRight", true, 20, 1184),
    ])
    func portraitPoint(display: String, device: String, isPad: Bool, x: Double, y: Double) throws {
        let screen = try state(display: display, device: device, isPad: isPad).screen
        #expect(try DeviceScreenReader.portraitPoint(CoordinatePair(x: 10, y: 20), on: screen) == CGPoint(x: x, y: y))
    }

    @Test("a point off the screen, or on one with an uncertain orientation, is refused")
    func badPoint() throws {
        func code(_ point: CoordinatePair, _ screen: DeviceState.Screen?) -> String? {
            do { _ = try DeviceScreenReader.portraitPoint(point, on: screen); return nil } catch { return (error as? DeviceReadError)?.code }
        }
        #expect(try code(CoordinatePair(x: 431, y: 1), state().screen) == "point_off_screen")
        #expect(try code(CoordinatePair(x: 1, y: 1), state(display: "rot270", device: "portrait", isPad: true).screen) == "stale_orientation")
        #expect(try code(CoordinatePair(x: 1, y: 1), state(display: "rot180", device: "portraitUpsideDown", isPad: true).screen) == "stale_orientation")
    }

    @Test("an orientation that the app in front does not have is not used and not told", .timeLimit(.minutes(1)), arguments: [false, true])
    func oldOrientation(isOld: Bool) async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("Buy", [])]
        device.frames = [1: isOld ? CGRect(x: 0, y: 0, width: 834, height: 1194) : CGRect(x: 0, y: 0, width: 1194, height: 834)]
        let screen = try screen(device, state: state(display: "rot180", device: "portraitUpsideDown", isPad: true))
        try await screen.session { session in
            #expect(try await session.snapshot().orientation == (isOld ? nil : .landscapeLeft))
            if isOld {
                await #expect { _ = try await session.element(at: CoordinatePair(x: 1, y: 1)) } throws: {
                    ($0 as? DeviceReadError)?.code == "stale_orientation"
                }
            } else {
                _ = try await session.element(at: CoordinatePair(x: 1, y: 1))
            }
        }
    }

    @Test("the result has the same shape as that of a simulator")
    func result() throws {
        let elements = Data("""
        [{"type":"Application","AXLabel":"Shop","frame":{"x":0,"y":0,"width":932,"height":430},"children":[
          {"type":"Button","AXLabel":"Buy","AXUniqueId":"buy","enabled":true,"frame":{"x":10,"y":200,"width":80,"height":40},"children":[]}]}]
        """.utf8)
        let snapshot = DeviceScreenReader.Snapshot(
            elements: elements, orientation: .landscapeLeft, report: DeviceReadReport(method: .frames, reconnected: true), digest: 0)
        let result = try DescribeUI.physicalExecutionResult(from: PhysicalScreen(snapshot), includeRaw: false)
        #expect(result.kind == "physical")
        #expect(result.appLabel == "Shop")
        #expect(result.orientation == "landscape-left")
        #expect(result.screen?.width == 932)
        #expect(result.entries.map(\.uniqueId) == ["buy"])
        #expect(result.outline.contains("@1  Button  \"Buy\"  #buy  (10,200 80x40)"))
        #expect(result.deviceRead?.reconnected == true)
        #expect(result.raw == nil)
        #expect(try DescribeUI.physicalExecutionResult(from: PhysicalScreen(snapshot), includeRaw: true).raw != nil)
        #expect(result.commandAdvisory == nil)
    }

    @Test("an incomplete web page is told in each format of the output", arguments: [true, false])
    func webPageAdvisory(isComplete: Bool) throws {
        let snapshot = DeviceScreenReader.Snapshot(
            elements: Data(#"[{"type":"Application","AXLabel":"Shop","children":[]}]"#.utf8), orientation: .portrait,
            report: DeviceReadReport(method: .frames, webPage: .init(added: 3, removed: 2, isComplete: isComplete)), digest: 0)
        let result = try DescribeUI.physicalExecutionResult(from: PhysicalScreen(snapshot), includeRaw: false)
        #expect(result.commandAdvisory?.kind == (isComplete ? nil : .webPageIncomplete))
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(result.deviceRead)) as? [String: Any])
        #expect(json["webPage"] as? NSDictionary == ["added": 3, "removed": 2, "isComplete": isComplete])
    }

    // MARK: After an action

    private func home() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sim-use-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// For a screen that comes to rest. The usual 3 seconds can pass before the
    /// first read on a CI machine with few cores, where all tests start at once.
    private func patientSettle(home: URL) -> PhysicalActionSettle {
        PhysicalActionSettle(udid: "device", baseline: .read(udid: "device", home: home), limit: 50)
    }

    /// Stores what `ui` stores, changes the device, and watches it as after an action.
    private func act(on device: FakeDevice, home: URL, _ change: () -> Void) async throws -> ActionObservation {
        let screen = try screen(device)
        let before = try await screen.session { try await PhysicalScreen($0.snapshot()) }
        _ = DescribeUI.writePhysicalAliases(before, udid: "device", home: home)
        change()
        return await patientSettle(home: home).observe(on: screen, home: home)
    }

    @Test("Launch gives the whole first screen and identifies another process", arguments: [7, 8])
    func launchScreen(pid: Int) async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("Ready", [])]
        device.frames[1] = CGRect(x: 0, y: 0, width: 430, height: 932)
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        var watch = patientSettle(home: home)
        let wait = LaunchedAppWait(limit: 0, isRunning: { true })
        watch.launch = (pid, wait)
        let result = await watch.observe(on: try screen(device), home: home)
        #expect(result.screen?.contains("Ready") == true)
        #expect((wait.otherApp == nil) == (pid == 7))
        #expect(try OutlineCache.read(udid: "device", home: home).processID == 7)
    }

    @Test("the last read after an action is complete, and gives the changes and the numbers", .timeLimit(.minutes(1)))
    func settle() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2, 3]), 2: ("2", []), 3: ("3", [])]
        device.frames[1] = CGRect(x: 0, y: 0, width: 430, height: 932)
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let result = try await act(on: device, home: home) { device.elements[3] = ("Three", []) }
        #expect(result.outcome == .changed)
        #expect(result.lines.contains { $0.contains("Three") })
        #expect(result.snapshotId != nil)
        let stored = try OutlineCache.read(udid: "device", home: home)
        #expect(stored.snapshotId == result.snapshotId)
        #expect(stored.processID == 7)
        #expect(stored.entries.map(\.label) == ["2", "Three"])
    }

    @Test("a web page is watched without a request for all its elements, and keeps the numbers", .timeLimit(.minutes(1)))
    func settleOnWebPage() async throws {
        let device = webApp(CGRect(x: 0, y: 110, width: 430, height: 790))
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        var requests = 0
        let result = try await act(on: device, home: home) {
            requests = device.smallRequestCount
            device.elements[2] = ("Other title", [])
        }
        #expect(device.smallRequestCount == requests)
        #expect(result.outcome == .noBaseline)
        #expect(result.incompleteWebPage == true)
        #expect(result.text.contains("Your earlier @N were not updated: run `sim-use ui`"))
        #expect(try OutlineCache.read(udid: "device", home: home).entries.contains { $0.label == "Title" })
    }

    @Test("a read that does not end in time ends the watch, and is not a failure", .timeLimit(.minutes(1)))
    func settleWithoutAnswer() async throws {
        let device = FakeDevice()
        let screen = try DeviceScreenReader.Screen(state: state(), connect: { _ in try device.connect(.isSilent) }, currentState: { _ in try state() })
        let result = await PhysicalActionSettle(
            udid: "device", baseline: .init(items: nil, snapshotId: nil, appPackage: nil), limit: 0.3).observe(on: screen)
        #expect(result.outcome == .notSettled)
        #expect(result.text.contains("the read of the screen had not ended"))
        #expect(device.sessions == ["start", "end"])
    }

    /// A step that does not end in the time of a test.
    private final class Stuck: @unchecked Sendable {
        private let gate = DispatchSemaphore(value: 0)
        func wait() { _ = gate.wait(timeout: .now() + 50) }
        func open() { for _ in 0..<10 { gate.signal() } }
    }

    enum SlowStep: CaseIterable { case state, connection, stateOfNewApp }

    @Test("the limit of a watch is also that of the state of the device and of the connection", .timeLimit(.minutes(1)), arguments: SlowStep.allCases)
    func settleWithSlowStep(_ slow: SlowStep) async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("2", []), 100: ("Other", [2])]
        device.frames[1] = CGRect(x: 0, y: 0, width: 430, height: 932)
        let home = try home()
        let stuck = Stuck()
        defer {
            stuck.open()
            try? FileManager.default.removeItem(at: home)
        }
        var isSent = false
        let screen = try DeviceScreenReader.Screen(state: state(), connect: { _ in
            if isSent, slow == .connection { stuck.wait() }
            return try device.connect()
        }, currentState: { end in
            try await DeviceScreenReader.withScreen(of: "device", until: end, environment: [:], info: { _ in
                stuck.wait()
                return Data()
            }) { _ in try state() }
        })
        let before = try await screen.session { try await PhysicalScreen($0.snapshot()) }
        _ = DescribeUI.writePhysicalAliases(before, udid: "device", home: home)
        let stored = try OutlineCache.read(udid: "device", home: home)
        isSent = true
        device.front = 100
        let settle = PhysicalActionSettle(udid: "device", baseline: .read(udid: "device", home: home), limit: 0.5)
        var result: ActionObservation?
        let time = await ContinuousClock().measure {
            result = await settle.observe(open: { end, body in
                guard slow == .state else { return try await body(screen) }
                return try await DeviceScreenReader.withScreen(of: "device", until: end, environment: [:], info: { _ in
                    stuck.wait()
                    return Data()
                }, body)
            }, home: home)
        }
        #expect(time < .seconds(25), "\(time)")
        #expect(result?.outcome == .notSettled)
        #expect(result?.readError == ActionSettle.TimeIsOver().errorDescription)
        #expect(result?.snapshotId == nil)
        #expect(try OutlineCache.read(udid: "device", home: home).snapshotId == stored.snapshotId)
        // Each session that started has its end.
        #expect(device.sessions.filter { $0 == "start" }.count == device.sessions.filter { $0 == "end" }.count)
    }

    /// Scrolls a list by 5 rows with each swipe. `swipe` gets the number of the swipe.
    private func scroll(
        _ arguments: [String], swipe: @escaping (Int) throws -> CommandAdvisory? = { _ in nil },
        check: (ScrollResult, OutlineCache.Payload) throws -> Void = { _, _ in }
    ) async throws {
        let device = FakeDevice()
        func show(rows: ClosedRange<Int>) {
            device.elements = [1: ("App", rows.map { UInt64($0) + 10 })]
            device.frames[1] = CGRect(x: 0, y: 0, width: 430, height: 932)
            for (place, row) in rows.enumerated() {
                device.elements[UInt64(row) + 10] = ("Row \(row)", [])
                device.frames[UInt64(row) + 10] = CGRect(x: 0, y: 120 + Double(place) * 70, width: 430, height: 60)
            }
        }
        show(rows: 0...9)
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        var count = 0
        let result = try await PhysicalScroll.run(
            .parse(["down", "--in", "0,120,430,700"] + arguments), udid: "device", open: { try await $1(screen(device)) }, home: home
        ) { from, to in
            #expect(from.y > to.y)
            count += 1
            let advisory = try swipe(count)
            show(rows: count * 5...count * 5 + 9)
            return advisory
        }
        #expect(result.scrolls == count)
        try check(result, OutlineCache.read(udid: "device", home: home))
    }

    @Test("a scroll goes on until its target is on the screen, and the target has a number", .timeLimit(.minutes(1)))
    func scroll() async throws {
        try await scroll(["--until", "Row 14"], check: { result, stored in
            #expect(result.scrolls == 1)
            #expect(result.commandAdvisory == nil)
            let match = try #require(result.matches.first)
            #expect(stored.entries.first { $0.label == "Row 14" }?.aliases.at == match.aliases.at)
        })
    }

    @Test("a scroll gives the advisory of its swipes one time, and not in its data", .timeLimit(.minutes(1)))
    func scrollAdvisory() async throws {
        try await scroll(["--until", "Row 19"], swipe: { .init(kind: .inputServiceWorn, message: "\($0) connections") }) { result, _ in
            #expect(result.scrolls == 2)
            #expect(result.commandAdvisory == .init(kind: .inputServiceWorn, message: "2 connections"))
            let data = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
            #expect(!data.contains("connections") && !data.contains("dvisory"))
        }
        try await scroll(["--until", "Row 3"], swipe: { _ in .init(kind: .inputServiceWorn, message: "") }) { result, _ in
            #expect(result.scrolls == 0 && result.commandAdvisory == nil)
        }
    }

    @Test("a refused swipe is not counted as sent, and only an unknown result says so", .timeLimit(.minutes(1)))
    func scrollRefused() async throws {
        func failure(at swipe: Int, _ failure: DeviceInputFailure) async throws -> (code: String?, text: String, hint: String) {
            let error = try #require(await #expect(throws: (any Error).self) {
                try await scroll(["--until", "Row 99"], swipe: { if $0 == swipe { throw IOSDeviceInputError(failure) } else { nil } })
            })
            return ((error as? CodeProviding)?.code, error.localizedDescription, (error as? HintProviding)?.hint ?? "")
        }
        let locked = DeviceInputFailure(.deviceLocked, "The device is locked. No input was sent.", hint: "Unlock the device, then run the command again.")
        #expect(try await failure(at: 1, locked) == ("device_locked", "The device is locked. No input was sent.", "Unlock the device, then run the command again."))
        #expect(try await failure(at: 2, locked) == (
            "device_locked",
            "scroll_refused: 1 scroll down sent. The next one was not sent: The device is locked. No input was sent.",
            "Do not repeat this command: the screen moved already. When the device takes input again, run sim-use ui and scroll on from there."))
        let unknown = try await failure(at: 1, .outcomeUnknown("The helper ended."))
        #expect(unknown.code == "outcome_unknown")
        #expect(unknown.text.hasPrefix("scroll_unknown: Scroll 1 may have been sent."), "\(unknown.text)")
    }

    @Test("the time limit of a scroll is also that of the state of the device", .timeLimit(.minutes(1)), arguments: [true, false])
    func scrollWithSlowState(_ isStuck: Bool) async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("2", [])]
        device.frames[1] = CGRect(x: 0, y: 0, width: 430, height: 932)
        let stuck = Stuck()
        defer { stuck.open() }
        await #expect {
            try await PhysicalScroll.run(.parse(["down", "--until", "Row", "--timeout", "1"]), udid: "device", open: { end, body in
                guard isStuck else {
                    // The state came in time, but it left no time for a read that needs 0.5 s.
                    try await Task.sleep(for: .seconds(0.9))
                    return try await body(screen(device))
                }
                return try await DeviceScreenReader.withScreen(of: "device", until: end, environment: [:], info: { _ in
                    stuck.wait()
                    return Data()
                }, body)
            }) { _, _ in
                Issue.record("a swipe was sent")
                return nil
            }
        } throws: {
            $0.localizedDescription.hasPrefix("scroll_timeout: Reached the 1s search limit after 0 scrolls down. No swipe sent.")
        }
    }

    @Test("a scroll does not wait longer than its time limit for a read, and says whether it sent something", .timeLimit(.minutes(1)))
    func scrollWithoutAnswer() async throws {
        let device = FakeDevice()
        let screen = try DeviceScreenReader.Screen(state: state(), connect: { _ in try device.connect(.isSilent) }, currentState: { _ in try state() })
        await #expect {
            try await PhysicalScroll.run(.parse(["down", "--until", "Row", "--timeout", "0.5"]), udid: "device", open: { try await $1(screen) }) { _, _ in
                Issue.record("a swipe was sent")
                return nil
            }
        } throws: {
            $0.localizedDescription == "scroll_timeout: Reached the 0.5s search limit after 0 scrolls down. No swipe sent."
        }
    }

    @Test("another process in front makes every number new", .timeLimit(.minutes(1)))
    func settleInOtherApp() async throws {
        let device = FakeDevice()
        device.elements = [1: ("App", [2]), 2: ("2", [])]
        device.frames[1] = CGRect(x: 0, y: 0, width: 430, height: 932)
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let screen = try screen(device)
        let read = try await screen.session { try await PhysicalScreen($0.snapshot()) }
        let old = OutlineCache.makePayload(outline: read.outline, udid: "device", processID: 6)
        try OutlineCache.writePayload(old, udid: "device", home: home)
        let result = await patientSettle(home: home).observe(on: screen, home: home)
        #expect(result.appChange == "process 6 -> process 7")
        #expect(result.screen?.contains("@2") == true)
    }

    @Test("a fast read and a complete read of the same screen have the same digest", .timeLimit(.minutes(1)))
    func movement() async throws {
        let device = webApp(CGRect(x: 0, y: 110, width: 430, height: 790))
        let screen = try screen(device)
        let first = try await screen.session { try await $0.movement() }
        #expect(first.hasWebPage && first.appLabel == "App")
        #expect(try await screen.session { try await $0.snapshot() }.digest == first.digest)
        device.frames[2] = CGRect(x: 0, y: 61, width: 100, height: 20)
        #expect(try await screen.session { try await $0.movement() }.digest != first.digest)
    }

    @Test("a wait goes on after a read that stops, and the errors of the state stay", .timeLimit(.minutes(1)))
    func retry() async throws {
        var reads = 0
        func run(_ code: String, for time: Duration) async throws -> Int {
            reads = 0
            return try await PhysicalScreen.retrying(until: .now + time, pause: .milliseconds(1)) {
                reads += 1
                if reads < 3 { throw DeviceReadError(code: code, errorDescription: nil, hint: nil) }
                return reads
            }
        }
        #expect(try await run("device_read_failed", for: .seconds(20)) == 3)
        await #expect(throws: DeviceReadError.self) { try await run("device_locked", for: .seconds(20)) }
        #expect(reads == 1)
        await #expect(throws: DeviceReadError.self) { try await run("device_read_failed", for: .zero) }
        #expect(reads == 1)
    }

    // MARK: The way to the service

    @Test("the directory is opened only when the port of the service is not known")
    func knownPort() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("sim-use-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        var (port, opened, owner): (UInt16, Int, String) = (7, 0, "A")
        func service(at address: String = "fd30::1") -> TranslatorService {
            TranslatorService(udid: "A", address: address, home: home, directory: { _ in
                opened += 1
                return (owner, port, -1)
            }, dial: { _, wanted in
                guard wanted == port else { throw RemoteServiceDirectory.Failure("refused") }
                return Int32(wanted)
            })
        }
        let first = service()
        #expect(try (first.connect(), first.connect(), service().connect()) == (7, 7, 7))
        #expect(opened == 1)
        // A new tunnel.
        #expect(try service(at: "fd31::1").connect() == 7)
        #expect(opened == 2)
        port = 8
        #expect(try service(at: "fd31::1").connect() == 8)
        #expect(opened == 3)
        // Another service has the port now, and closes the connection.
        let last = service(at: "fd31::1")
        #expect(try (last.connect(), last.connect(isRetry: true), last.connect(isRetry: true)) == (8, 8, 8))
        #expect(opened == 4)
        service(at: "fd31::1").forget()
        owner = "B"
        #expect(throws: RemoteServiceDirectory.Failure.self) { try service(at: "fd31::1").connect() }
        #expect(throws: RemoteServiceDirectory.Failure.self) { try service(at: "fd31::1").connect() }
        #expect(opened == 6)
    }

    @Test("a read starts again at the present port when the known one belongs to another service")
    func oldPort() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("sim-use-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let device = FakeDevice()
        device.elements = [1: ("App", [])]
        func service(_ port: UInt16) -> TranslatorService {
            TranslatorService(udid: "A", address: "fd30::1", home: home, directory: { _ in ("A", port, -1) }, dial: { _, wanted in
                try device.connect(wanted == 8 ? .answers : .closesAtFirstRequest)
            })
        }
        _ = try service(7).connect()
        let present = service(8)
        let (reading, reconnected) = try await DeviceScreenReader.tree(point: nil, includeRaw: false) { try present.connect(isRetry: $0) }
        #expect(reading.tree["AXLabel"] as? String == "App")
        #expect(reconnected)
    }

    @Test("the port of the directory comes from the connection of remoted to this device")
    func directoryPort() {
        let list = """
        ,state,
        remoted.401,,
        tcp6 fd30:ef20:f7e1::2.50123<->fd30:ef20:f7e1::1.58783,Established,
        tcp6 fdc6:912c:eae2::2.50124<->fdc6:912c:eae2::1%utun14.49152,Established,
        tcp6 fdc6:912c:eae3::2.50124<->fdc6:912c:eae3::1.49153,SynSent,
        """
        #expect(RemoteServiceDirectory.port(of: "fdc6:912c:eae2:0::1", in: list) == 49152)
        #expect(RemoteServiceDirectory.port(of: "fd30:ef20:f7e1::1", in: list) == 58783)
        #expect(RemoteServiceDirectory.port(of: "fdc6:912c:eae3::1", in: list) == nil)
        #expect(RemoteServiceDirectory.port(of: "", in: list) == nil)
    }

    private func little(_ values: UInt32...) -> Data { values.reduce(into: Data()) { data, value in withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } } }
    private func text(_ value: String) -> Data {
        let bytes = Data(value.utf8) + [0]
        return bytes + Data(count: (4 - bytes.count % 4) % 4)
    }
    private func dictionary(_ values: [(String, Data)]) -> Data {
        little(0xF000, 0, UInt32(values.count)) + values.reduce(Data()) { $0 + text($1.0) + $1.1 }
    }
    private func string(_ value: String) -> Data { little(0x9000, UInt32(value.utf8.count + 1)) + text(value) }

    @Test("the list of services is read also when it comes in pieces", .timeLimit(.minutes(1)))
    func directory() throws {
        let services = dictionary([("a.service", dictionary([("Port", string("50001"))])), ("no.port", dictionary([]))])
        let body = little(0x4213_3742, 5) + dictionary([
            ("Count", little(0x4000, 7, 0)), ("Ready", little(0x2000, 1)),
            ("Properties", dictionary([("UniqueDeviceID", string("UDID-1"))])), ("Services", services),
        ])
        let message = RemoteServiceDirectory.message(0x101, body)
        let stream = RemoteServiceDirectory.frame(4, flags: 0, stream: 0, Data()) + RemoteServiceDirectory.frame(6, flags: 0, stream: 0, Data(count: 8))
            + RemoteServiceDirectory.frame(0, flags: 0, stream: 1, message.prefix(50)) + RemoteServiceDirectory.frame(0, flags: 0, stream: 1, message.dropFirst(50))
        func open(_ data: Data) throws -> RemoteServiceDirectory {
            var pair: [Int32] = [-1, -1]
            try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
            defer { close(pair[0]) }
            let sent = data.withUnsafeBytes { write(pair[1], $0.baseAddress!, data.count) }
            try #require(sent == data.count)
            shutdown(pair[1], SHUT_WR)
            defer { close(pair[1]) }
            return try RemoteServiceDirectory(descriptor: pair[0])
        }
        let directory = try open(stream)
        #expect(directory.udid == "UDID-1")
        #expect(try directory.port(of: "a.service") == 50001)
        #expect(throws: RemoteServiceDirectory.Failure.self) { try directory.port(of: "no.port") }
        #expect(throws: RemoteServiceDirectory.Failure.self) { try open(stream.dropLast(20)) }
    }
}
