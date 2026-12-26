// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import AppKit
import FBSimulatorControl
@testable import iOSSimBackend
import Testing

@Suite("Accessibility tree reader")
struct AccessibilityTreeReaderTests {
    /// Elements that answer from a table. A read of a tree that does not end fails.
    private final class App {
        var values: [UInt64: AccessibilityTreeReader.Values] = [:]
        private(set) var requests: [[TranslatorClient.Attribute]] = []

        init() throws {
            try SimulatorControlFrameworkLoader.accessibilityFrameworks.loadPrivateFrameworks(nil)
        }

        func element(_ id: UInt64, pid: pid_t = 7) -> AXPTranslationObject {
            let element = AXPTranslationObject()!
            element.pid = pid
            element.objectID = id
            return element
        }

        func reader(includeRaw: Bool = false) -> AccessibilityTreeReader {
            AccessibilityTreeReader(includeRaw: includeRaw) { [self] attributes, element in
                requests.append(attributes)
                try #require(requests.count < 50)
                return values[element.objectID]?.filter { attributes.contains($0.key) }
            }
        }

        /// Gives each element its name as the label.
        func link(_ children: [UInt64: [UInt64]]) {
            for (id, ids) in children { values[id] = [.label: "\(id)", .children: ids.map { element($0) }] }
        }
    }

    private func labels(_ node: [String: Any]) -> [String] {
        [node["AXLabel"] as? String ?? ""] + (node["children"] as? [[String: Any]] ?? []).flatMap(labels)
    }

    private func text(_ values: [String: Any]) throws -> String {
        String(data: try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .withoutEscapingSlashes]), encoding: .utf8)!
    }

    // MARK: Values

    private func values(role: Int, isRemote: Bool = false, label: Any = "Save") -> AccessibilityTreeReader.Values {
        [
            .frame: NSValue(rect: CGRect(x: 1, y: 2.5, width: 30, height: 40)), .role: role, .isRemoteElement: isRemote,
            .label: label, .value: 3, .identifier: "save", .isEnabled: true, .traits: UInt64(1), .help: "Saves",
            .subrole: 3, .customActions: [["AXPCustomActionName": "Delete"] as NSDictionary],
        ]
    }

    @Test("the reader keeps all trait names, including an unknown bit")
    func multipleTraits() {
        var attributes = values(role: 2)
        attributes[.traits] = (UInt64(1) << 63) | 9
        let result = AccessibilityTreeReader.dictionary(attributes, pid: 7, includeRaw: true)
        #expect(result["traits"] as? [String] == ["Button", "Selected", "Unknown"])
    }

    @Test("each value has its place in the dictionary")
    func allValues() throws {
        let compact = AccessibilityTreeReader.dictionary(values(role: 2), pid: 7, includeRaw: false)
        try #expect(text(compact) == """
        {"AXFrame":"{{1, 2.5}, {30, 40}}","AXLabel":"Save","AXUniqueId":"save","AXValue":3,"enabled":true,\
        "frame":{"height":40,"width":30,"x":1,"y":2.5},"pid":7,"role":"AXButton","traits":["Button"],"type":"Button"}
        """)
        let raw = AccessibilityTreeReader.dictionary(values(role: 2), pid: 7, includeRaw: true)
            .filter { compact[$0.key] == nil }
        try #expect(text(raw) == """
        {"content_required":false,"custom_actions":["Delete"],"help":"Saves","role_description":"\
        \(NSAccessibility.Role.button.description(with: .switch) ?? "")","subrole":"AXSwitch","title":null}
        """)
    }

    @Test("an element without values has nulls and not absent keys")
    func noValues() throws {
        try #expect(text(AccessibilityTreeReader.dictionary([:], pid: 7, includeRaw: true)) == """
        {"AXFrame":"{{0, 0}, {0, 0}}","AXLabel":null,"AXUniqueId":null,"AXValue":null,"content_required":false,\
        "custom_actions":[],"enabled":false,"frame":{"height":0,"width":0,"x":0,"y":0},"help":null,"pid":7,\
        "role":null,"role_description":null,"subrole":null,"title":null,"traits":null,"type":null}
        """)
    }

    @Test("the holder of remote content is a group, also with an unknown role", arguments: [0, 2, 99])
    func remoteHolder(role: Int) {
        let result = AccessibilityTreeReader.dictionary(values(role: role, isRemote: true), pid: 7, includeRaw: false)
        #expect(result["role"] as? String == "AXGroup")
        #expect(result["type"] as? String == "Group")
    }

    @Test("an unknown role is null", arguments: [0, 22, 99])
    func unknownRole(role: Int) {
        #expect(AccessibilityTreeReader.dictionary(values(role: role), pid: 7, includeRaw: false)["role"] is NSNull)
    }

    @Test("a label with attributes becomes plain text")
    func attributedLabel() {
        let label = NSAttributedString(string: "Save", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        #expect(AccessibilityTreeReader.dictionary(values(role: 2, label: label), pid: 7, includeRaw: false)["AXLabel"] as? String == "Save")
    }

    @Test("the role description of the app comes before that of the role")
    func roleDescription() {
        var given = values(role: 2)
        given[.roleDescription] = "toggle"
        #expect(AccessibilityTreeReader.dictionary(given, pid: 7, includeRaw: true)["role_description"] as? String == "toggle")
    }

    // MARK: Requests

    @Test("each element of a tree takes one request, and only the raw tree asks for raw details")
    func requests() throws {
        for includeRaw in [false, true] {
            let app = try App()
            app.link([1: [2, 3], 2: [], 3: []])
            _ = try app.reader(includeRaw: includeRaw).tree(from: app.element(1))
            #expect(app.requests.count == 3)
            #expect(app.requests.allSatisfy { $0.contains(.activationPoint) && $0.contains(.children) })
            #expect(app.requests.allSatisfy { $0.contains(.roleDescription) == includeRaw })
        }
    }

    @Test("a hit-test asks for children only when it is nested")
    func pointRequests() throws {
        let app = try App()
        app.link([1: [2], 2: []])
        try #expect(labels(app.reader().element(app.element(1), nested: false)) == ["1"])
        #expect(app.requests.count == 1 && !app.requests[0].contains(.children))
        try #expect(labels(app.reader().element(app.element(1), nested: true)) == ["1", "2"])
        #expect(app.requests.allSatisfy { !$0.contains(.activationPoint) })
    }

    // MARK: Cycles

    @Test("an element that is its own child is read one time")
    func ownChild() throws {
        let app = try App()
        app.link([1: [2, 3], 2: [2], 3: []])
        try #expect(labels(app.reader().tree(from: app.element(1))) == ["1", "2", "3"])
    }

    @Test("a longer cycle ends, and the other children stay")
    func longerCycle() throws {
        let app = try App()
        app.link([1: [2], 2: [3], 3: [2, 1, 4], 4: []])
        try #expect(labels(app.reader().tree(from: app.element(1))) == ["1", "2", "3", "4"])
    }

    @Test("an element with two parents is not a cycle")
    func twoParents() throws {
        let app = try App()
        app.link([1: [2, 3], 2: [4], 3: [4], 4: []])
        try #expect(labels(app.reader().tree(from: app.element(1))) == ["1", "2", "4", "3", "4"])
    }

    @Test("the same number in another process is another element")
    func sameNumberInAnotherProcess() throws {
        let app = try App()
        app.values[1] = [.label: "1", .children: [app.element(2, pid: 8)]]
        app.values[2] = [.label: "2", .children: [app.element(1, pid: 8)]]
        let tree = try app.reader().tree(from: app.element(1))
        #expect(labels(tree) == ["1", "2", "1"])
        #expect(AccessibilityTreeReader.pids(in: tree) == [7, 8])
    }

    // MARK: Elements of other processes

    @Test("the grid keeps one step from each side of the region")
    func grid() {
        #expect(AccessibilityTreeReader.gridPoints(in: CGRect(x: 10, y: 20, width: 200, height: 151)) == [
            CGPoint(x: 60, y: 70), CGPoint(x: 110, y: 70), CGPoint(x: 60, y: 120), CGPoint(x: 110, y: 120),
        ])
        #expect(AccessibilityTreeReader.gridPoints(in: CGRect(x: 0, y: 0, width: 100, height: 100)).isEmpty)
    }

    @Test("the grid gives each new frame one time, with its activation point, and skips known processes")
    func remoteElements() throws {
        let app = try App()
        for (id, x) in [(1, 0), (2, 0), (3, 50), (4, 90)] as [(UInt64, CGFloat)] {
            app.values[id] = [
                .label: "\(id)", .frame: NSValue(rect: CGRect(x: x, y: 0, width: 9, height: 9)),
                .activationPoint: NSValue(point: CGPoint(x: x + 1, y: 2)),
            ]
        }
        let hits = [app.element(1, pid: 8), app.element(1, pid: 8), app.element(2, pid: 8), nil, app.element(3, pid: 7), app.element(4, pid: 9)]
        let points = hits.indices.map { CGPoint(x: $0, y: 0) }
        let found = try app.reader().remoteElements(at: points, excluding: [7]) { hits[Int($0.x)] }
        #expect(found.flatMap(labels) == ["1", "4"])
        #expect(found[1]["activation_point"] as? [String: CGFloat] == ["x": 91, "y": 2])
    }

    // MARK: Recovery

    @Test("a frontmost application with a frame needs no recovery")
    func noRecovery() async throws {
        let found = try await FrontmostApplicationReader.read(
            find: { "app" }, read: { ($0 + " tree", hasFrame: true) }, recover: { Issue.record("recovered") })
        #expect(found?.value == "app tree")
    }

    @Test("no application, or one without a frame, recovers and reads one time more", arguments: [nil, "dead"])
    func recovery(first: String?) async throws {
        var app = first
        let found = try await FrontmostApplicationReader.read(
            find: { app }, read: { ($0, hasFrame: $0 != "dead") }, recover: { app = "alive" })
        #expect(found?.value == "alive")
    }

    @Test("an application without a frame after the recovery is the result")
    func recoveryWithoutFrame() async throws {
        var recoveries = 0
        let found = try await FrontmostApplicationReader.read(
            find: { "shell" }, read: { ($0, hasFrame: false) }, recover: { recoveries += 1 })
        #expect(found?.value == "shell" && recoveries == 1)
    }

    @Test("a request without an answer is not a reason to recover")
    func noAnswerDoesNotRecover() async {
        await #expect(throws: AccessibilityNoAnswerError.self) {
            _ = try await FrontmostApplicationReader.read(
                find: { throw AccessibilityNoAnswerError(udid: "U", detail: "") }, read: { (_: Int) in (0, hasFrame: true) },
                recover: { Issue.record("recovered") })
        }
    }
}
