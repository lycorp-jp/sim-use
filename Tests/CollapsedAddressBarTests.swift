// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
@testable import iOSSimBackend
import SimUseCore
import Testing

@MainActor @Suite("The collapsed address bar of Safari")
struct CollapsedAddressBarTests {
    private let phone = CGRect(x: 0, y: 0, width: 402, height: 874)

    private func node(_ role: String, _ label: String, _ frame: CGRect, id: String? = nil, traits: [String] = []) -> [String: Any] {
        var node: [String: Any] = [
            "role": role, "AXLabel": label, "traits": traits,
            "frame": ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height],
        ]
        node["AXUniqueId"] = id
        return node
    }

    /// A row of a page with its centre at `y`.
    private func row(_ y: CGFloat) -> [String: Any] {
        node("AXLink", "Row \(Int(y))", CGRect(x: 0, y: y - 10, width: 139, height: 20), traits: ["Link", "WebContent"])
    }

    private func labels(_ bar: [String: Any], _ rows: [CGFloat], display: CGRect) -> (labels: [String], count: Int) {
        let app: [String: Any] = ["role": "AXApplication", "AXLabel": "Safari", "children": [bar] + rows.map(row)]
        let result = CollapsedAddressBar.leaveOut(of: [app], display: display)
        let children = result.roots[0]["children"] as? [[String: Any]] ?? []
        return (children.compactMap { $0["AXLabel"] as? String }, result.count)
    }

    @Test("the elements of the page in the strip are left out, and those above it stay")
    func collapsed() {
        let bar = node("AXGenericElement", "Address", CGRect(x: 175, y: 837, width: 53, height: 14), id: "TabBarItemTitle")
        let result = labels(bar, [781, 810, 811, 864], display: phone)
        #expect(result.labels == ["Address", "Row 781", "Row 810"])
        #expect(result.count == 2)
    }

    @Test("the open bar, and a bar at the top, change nothing")
    func otherBars() {
        let open = node("AXTextField", "Address", CGRect(x: 166, y: 806, width: 71, height: 20), id: "TabBarItemTitle")
        #expect(labels(open, [781, 864], display: phone).count == 0)
        let top = node("AXGenericElement", "Address", CGRect(x: 340, y: 40, width: 53, height: 14), id: "TabBarItemTitle")
        #expect(labels(top, [100, 1100], display: CGRect(x: 0, y: 0, width: 744, height: 1133)).count == 0)
    }

    @Test("a page that uses the identifier itself is not a bar")
    func identifierInPage() {
        let own = node("AXGenericElement", "Mine", CGRect(x: 0, y: 700, width: 50, height: 14), id: "TabBarItemTitle", traits: ["WebContent"])
        #expect(labels(own, [781, 864], display: phone).count == 0)
    }

    // MARK: SFSafariViewController

    @Test("the loss of remote frames takes priority over a general recovery note")
    func advisoryOrder() {
        func advisory(_ message: String) -> CommandAdvisory { CommandAdvisory(kind: .cutOffElements, message: message) }
        let bar = advisory("bar"), remote = advisory("remote"), frames = advisory("frames"), web = advisory("web"), cutOff = advisory("cut off")
        func shown(_ bar: CommandAdvisory?, _ remote: CommandAdvisory?, _ others: [CommandAdvisory?]) -> String? {
            CollapsedAddressBar.advisory(bar, remote: remote, others: others)?.message
        }
        let unknown = RemoteFrameCorrector.unknownPlaceAdvisory
        #expect(shown(nil, remote, [unknown, nil, nil]) == unknown.message)
        #expect(shown(bar, remote, [unknown, nil, nil]) == unknown.message)
        #expect(shown(bar, remote, [frames, web, cutOff]) == "bar")
        #expect(shown(nil, remote, [frames, web, cutOff]) == "remote")
        #expect(shown(bar, nil, [frames, web, cutOff]) == "frames")
        #expect(shown(bar, nil, [nil, web, cutOff]) == "web")
        #expect(shown(bar, nil, [nil, nil, cutOff]) == "bar")
        #expect(shown(nil, nil, [nil, nil, cutOff]) == "cut off")
        #expect(shown(nil, nil, [nil, nil, nil]) == nil)
    }

    private func urlLabel(y: CGFloat, traits: [String] = []) -> [String: Any] {
        node("AXGenericElement", "Address", CGRect(x: 175, y: y, width: 51, height: 14), id: "URL", traits: traits)
    }

    @Test("with the toolbar collapsed, the elements in the strip at the bottom are left out", arguments: [
        (CGRect(x: 0, y: 0, width: 402, height: 874), 63.85 as CGFloat, [825, 826, 864] as [CGFloat]),
        (CGRect(x: 0, y: 0, width: 375, height: 667), 23.15, [618, 619, 657]),
        // The open iPhone Duo.
        (CGRect(x: 0, y: 0, width: 669, height: 951), 63.85, [902, 903, 941]),
    ])
    func safariView(display: CGRect, label: CGFloat, rows: [CGFloat]) {
        let result = labels(urlLabel(y: label), rows, display: display)
        #expect(result.labels == ["Address", "Row \(Int(rows[0]))"])
        #expect(result.count == 2)
    }

    @Test("with the toolbar open, nothing is left out", arguments: ["ShareButton", "OpenInSafariButton"])
    func safariViewOpen(button: String) {
        let toolbar = node("AXGroup", "Toolbar", CGRect(x: 0, y: 791, width: 402, height: 83))
            .merging(["children": [node("AXButton", "Share", CGRect(x: 180, y: 800, width: 44, height: 44), id: button)]]) { $1 }
        // The open iPhone Duo in landscape can have a portrait root. Its buttons stay at the right.
        for (display, y) in [(phone, 864 as CGFloat), (CGRect(x: 0, y: 0, width: 669, height: 951), 941)] {
            let app: [String: Any] = ["role": "AXApplication", "children": [urlLabel(y: 63.85), toolbar, row(y)]]
            #expect(CollapsedAddressBar.leaveOut(of: [app], display: display).count == 0)
        }
    }

    @Test("landscape and an iPad have no strip, and a page can use the identifier itself")
    func safariViewOthers() {
        #expect(labels(urlLabel(y: 4.85), [392], display: CGRect(x: 0, y: 0, width: 874, height: 402)).count == 0)
        #expect(labels(urlLabel(y: 32), [1100], display: CGRect(x: 0, y: 0, width: 744, height: 1133)).count == 0)
        #expect(labels(urlLabel(y: 32), [735], display: CGRect(x: 0, y: 0, width: 1133, height: 744)).count == 0)
        #expect(labels(urlLabel(y: 63.85, traits: ["WebContent"]), [864], display: phone).count == 0)
    }
}
