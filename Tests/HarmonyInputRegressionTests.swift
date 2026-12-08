// SPDX-License-Identifier: Apache-2.0
#if canImport(HarmonyBackend)
import ArgumentParser
import Foundation
import HarmonyBackend
import SimUseCore
import Testing

@Suite("鸿蒙输入回归")
struct HarmonyInputRegressionTests {
    private func screen(_ buttons: [HarmonyLayoutNode]) -> HarmonyLayoutNode {
        HarmonyTargetFixture.node("root", bounds: "[0,0][300,300]", children: buttons)
    }

    private let next = HarmonyTargetFixture.node("Button", id: "next", bounds: "[10,20][30,40]", label: "下一步")
    private let other = HarmonyTargetFixture.node("Button", id: "other", bounds: "[210,220][230,240]", label: "其他")

    @Test("现场命中保护拒绝有歧义的落点", arguments: ["keyboard", "window", "reordered", "overlap", "block",
                                                "ancestor", "descendants", "keyboardOverlay", "duplicateLabel"])
    func ambiguousHit(scenario: String) throws {
        func button(_ bounds: String, ax: String = "101") -> HarmonyLayoutNode {
            .init(attributes: ["type": "Button", "clickable": "true", "id": "action", "accessibilityId": ax,
                               "text": "操作", "bounds": bounds])
        }
        func window(_ nodes: [HarmonyLayoutNode], id: String = "20") -> HarmonyLayoutNode {
            .init(attributes: ["type": "root", "bounds": "[0,0][300,300]", "bundleName": "org.example.app",
                               "hostWindowId": id], children: nodes)
        }
        let first = button("[20,160][80,240]")
        var saved = [window([first])]
        var live = saved
        switch scenario {
        case "keyboard":
            let panel = HarmonyTargetFixture.node("Stack", bounds: "[0,180][300,300]")
            live = [window([button("[20,0][80,240]")]),
                    HarmonyTargetFixture.node("root", bounds: "[0,0][300,300]", bundle: "org.example.inputmethod", children: [panel])]
        case "window": live = [window([first], id: "21")]
        case "reordered":
            saved = [window([first, button("[120,160][180,240]", ax: "102")])]
            live = [window([button("[20,160][80,240]", ax: "102"), button("[120,160][180,240]")])]
        case "overlap":
            saved = [window([first, HarmonyTargetFixture.node("Button", id: "overlay", bounds: "[40,180][90,250]", label: "关闭")])]
            live = saved
        case "ancestor", "descendants":
            let mode = scenario == "ancestor" ? "Block" : "BLOCK_DESCENDANTS"
            live = [window([.init(attributes: ["type": "Stack", "bounds": "[0,0][300,300]",
                                               "hitTestBehavior": "HitTestMode." + mode], children: [first])])]
        case "keyboardOverlay":
            let panel = HarmonyTargetFixture.node("Stack", bounds: "[0,180][300,300]", children: [first])
            saved = [window([]), HarmonyTargetFixture.node("root", bounds: "[0,0][300,300]",
                                                           bundle: "org.example.inputmethod", children: [panel])]
            live = saved + [window([.init(attributes: ["type": "Stack", "bounds": "[40,180][90,250]",
                                                       "hitTestBehavior": "HitTestMode.Block"])], id: "21")]
        case "duplicateLabel":
            saved = [window([HarmonyTargetFixture.node("Button", bounds: "[20,160][80,240]", label: "操作"),
                             HarmonyTargetFixture.node("Button", bounds: "[120,160][180,240]", label: "操作")])]
            live = saved
        default:
            live = [window([first, .init(attributes: ["type": "Stack", "bounds": "[40,180][90,250]",
                                                      "hitTestBehavior": "HitTestMode.Block"])])]
        }
        let fixture = try HarmonyTargetFixture(roots: saved)
        let snapshot = try fixture.describeUI()
        let target = try #require(snapshot.entries.first { $0.label == "操作" })
        try fixture.setCurrentLayout(live)
        #expect(try !fixture.run("tap", target: ["@\(target.aliases.at)"]).ok)
        #expect(try fixture.inputs().isEmpty)
    }

    @Test("同一坐标换成另一控件后，旧编号不能继续输入", arguments: ["tap", "long-press", "type"])
    func replacedControl(verb: String) throws {
        let fixture = try HarmonyTargetFixture(roots: [screen([next])])
        let snapshot = try fixture.describeUI()
        let entry = try #require(snapshot.entries.first { $0.uniqueId == "next" })
        let delete = HarmonyTargetFixture.node("Button", id: "delete", bounds: "[10,20][30,40]", label: "删除")
        try fixture.setCurrentLayout([screen([delete])])
        let response = try fixture.run(verb, target: ["@\(entry.aliases.at)"])
        #expect(!response.ok)
        #expect(try fixture.inputs().isEmpty)
    }

    @Test("禁用整棵触摸子树的覆盖层允许点击下方控件")
    func excludedOverlay() throws {
        let overlay = HarmonyLayoutNode(attributes: ["type": "Stack", "bounds": "[0,0][300,300]",
                                                    "hitTestBehavior": "HitTestMode.BLOCK_DESCENDANTS"],
                                        children: [HarmonyTargetFixture.node("Button", id: "blocked", bounds: "[10,20][30,40]")])
        let fixture = try HarmonyTargetFixture(roots: [screen([next, overlay])])
        let snapshot = try fixture.describeUI()
        let entry = try #require(snapshot.entries.first { $0.uniqueId == "next" })
        #expect(try fixture.run("tap", target: ["@\(entry.aliases.at)"]).ok)
        #expect(try fixture.inputs() == [HarmonyTargetFixture.expectedInput("tap", x: 20, y: 30)])
    }

    @Test("harmony type 单独指定坐标系时应在解析阶段拒绝输入")
    func coordinateSpaceWithoutPoint() throws {
        _ = try HarmonyTypeCommand.parse(["hello", "--device", "TEST1234"])
        #expect(throws: (any Error).self) {
            _ = try HarmonyTypeCommand.parse(["hello", "--coordinate-space", "native", "--device", "TEST1234"])
        }
    }

    @Test("直接调用 type 也必须先校验坐标系")
    func invalidTypeDoesNotSendInput() throws {
        let fixture = try HarmonyTargetFixture(roots: [screen([next])])
        #expect(throws: ValidationError.self) {
            _ = try fixture.run("type", target: ["--coordinate-space", "native"])
        }
        #expect(try fixture.inputs().isEmpty)
    }

    @Test("相同序列号在不同 hdc 服务使用各自的列表编号")
    func separateServers() throws {
        let cell = HarmonyTargetFixture.node("ListItem", id: "row", bounds: "[10,20][30,40]", label: "第一行")
        let list = HarmonyTargetFixture.node("List", id: "list", bounds: "[0,0][300,300]", children: [cell])
        let fixture = try HarmonyTargetFixture(roots: [screen([list])])
        let otherServer = fixture.controllerForServer("8720")
        let snapshot = try fixture.describeUI()
        let row = try #require(snapshot.entries.first { $0.uniqueId == "row" }?.aliases.list)
        let alias = "#\(row.index)@\(row.scope)"
        let targeting = try TapTargetingOptions.parse([])
        #expect(throws: HarmonyError.self) {
            _ = try HarmonyTapCommand.performTap(serial: fixture.serial, alias: alias, targeting: targeting, controller: otherServer)
        }
        #expect(try fixture.inputs().isEmpty)
        _ = try otherServer.describeUI(serial: fixture.serial, includeRaw: false)
        #expect(try fixture.run("tap", target: [alias]).ok)
        #expect(try fixture.inputs() == [HarmonyTargetFixture.expectedInput("tap", x: 20, y: 30)])
    }

    @Test("列表行复用相同 ID 时须拒绝旧行及其操作按钮", arguments: [false, true])
    func recycledRow(fixedDescription: Bool) throws {
        func page(_ title: String) -> HarmonyLayoutNode {
            let label = HarmonyLayoutNode(attributes: ["type": "Text", "id": "title", "bounds": "[0,0][100,30]",
                                                       "description": fixedDescription ? "项目名称" : "", "text": title])
            let row = HarmonyTargetFixture.node("ListItem", id: "row", bounds: "[0,0][300,100]", children: [label, next])
            return screen([HarmonyTargetFixture.node("List", id: "list", bounds: "[0,0][300,300]", children: [row])])
        }
        let fixture = try HarmonyTargetFixture(roots: [page("项目 A")])
        let snapshot = try fixture.describeUI()
        let button = try #require(snapshot.entries.first { $0.uniqueId == "next" })
        try fixture.setCurrentLayout([page("项目 B")])
        for alias in ["#1", "@\(button.aliases.at)"] {
            #expect(try !fixture.run("tap", target: [alias]).ok)
        }
        #expect(try fixture.inputs().isEmpty)
    }

    @Test("同序列号的 Android 快照不能覆盖鸿蒙上次显示的编号")
    func sameSerialAndroidSnapshot() throws {
        let fixture = try HarmonyTargetFixture(roots: [screen([next, other])])
        let snapshot = try fixture.describeUI()
        let entry = try #require(snapshot.entries.first { $0.uniqueId == "next" })
        // 模拟已有 Android 客户端写入的 v1 快照，同一编号在该设备指向另一坐标。
        let android = OutlineCache.Payload(
            version: 1, udid: fixture.serial, capturedAt: "2026-11-06T00:00:00Z",
            screen: .init(width: 300, height: 300),
            entries: [.init(aliases: entry.aliases, role: "Button", label: "其他", x: 220, y: 230, w: 20, h: 20)]
        )
        try OutlineCache.writePayload(android, udid: fixture.serial, home: fixture.home)
        #expect(try fixture.run("tap", target: ["@\(entry.aliases.at)"]).ok)
        let inputs = try fixture.inputs()
        #expect(inputs == [HarmonyTargetFixture.expectedInput("tap", x: 20, y: 30)])
    }

    @Test("默认中心的滚动失败后，诊断视图给出的编号仍指向原控件")
    func failedScrollPreservesAlias() async throws {
        let hidden = HarmonyTargetFixture.node("Button", id: "outside", bounds: "[0,-30][20,-10]")
        let fixture = try HarmonyTargetFixture(roots: [screen([hidden, next, other])])
        try FileManager.default.createDirectory(at: fixture.home, withIntermediateDirectories: true)
        let layout = fixture.home.appendingPathComponent("layout.json")
        try JSONEncoder().encode(fixture.roots).write(to: layout)
        let hdc = fixture.home.appendingPathComponent("hdc")
        let script = #"""
        #!/bin/sh
        case "$3" in
          file) cp "$TEST_LAYOUT" "$6" ;;
          shell)
            case "$4" in
              *"'uiInput'"*) printf '%s\n' "$4" >> "$TEST_INPUTS" ;;
              *"'dumpLayout'"*|*"'rm' '-f'"*) ;;
              *) exit 1 ;;
            esac
            marker=$(printf '%s' "$4" | sed -n 's/.*\(SIM_USE_EXIT_[A-Fa-f0-9]*\):%s.*/\1/p')
            printf '%s:0\n' "$marker" ;;
          *) exit 1 ;;
        esac
        """#
        try script.write(to: hdc, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hdc.path)
        let inputs = fixture.home.appendingPathComponent("inputs")
        let env = ["CFFIXED_USER_HOME": fixture.home.path, "HOME": fixture.home.path,
                   "SIM_USE_NO_DAEMON": "1", "SIM_USE_HDC": hdc.path,
                   "TEST_LAYOUT": layout.path, "TEST_INPUTS": inputs.path]
        let ui = try await TestHelpers.runSimUseCommand("harmony ui --include-offscreen --no-raw --json",
                                                       simulatorUDID: fixture.serial, environment: env)
        struct Envelope: Decodable { let data: DescribeUIResult }
        let snapshot = try JSONDecoder().decode(Envelope.self, from: Data(ui.output.utf8))
        let entry = try #require(snapshot.data.entries.first { $0.uniqueId == "next" })
        let outside = try #require(snapshot.data.entries.first { $0.uniqueId == "outside" })
        try #require(outside.aliases.at < entry.aliases.at)

        // 800 像素滑动超出 300 像素屏幕，下发手势前就会失败。
        let scroll = try await TestHelpers.runSimUseCommandAllowFailure("harmony scroll --distance 800",
                                                                       simulatorUDID: fixture.serial, environment: env)
        try #require(scroll.exitCode != 0 && scroll.output.contains("coordinates"), "\(scroll.output)")
        try #require(!FileManager.default.fileExists(atPath: inputs.path))
        _ = try await TestHelpers.runSimUseCommand("harmony tap @\(entry.aliases.at)",
                                                   simulatorUDID: fixture.serial, environment: env)
        let sent = try String(contentsOf: inputs, encoding: .utf8)
        #expect(sent.contains("'click' '20' '30'"))

        _ = try await TestHelpers.runSimUseCommand("harmony scroll --distance 100",
                                                   simulatorUDID: fixture.serial, environment: env)
        _ = try await TestHelpers.runSimUseCommand("harmony tap @\(entry.aliases.at)",
                                                   simulatorUDID: fixture.serial, environment: env)
        let events = try String(contentsOf: inputs, encoding: .utf8).split(separator: "\n")
        #expect(events.count == 3)
        #expect(events.last?.contains("'click' '20' '30'") == true)
    }
}
#endif
