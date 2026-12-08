// SPDX-License-Identifier: Apache-2.0
import CryptoKit
import Foundation
import SimUseCore

/// 私有快照同时发布编号和身份，避免两次并发 ui 产生混合记录。
struct HarmonyAliasSnapshot: Codable {
    struct Content: Codable, Equatable {
        let description: String
        let text: String

        init(_ node: HarmonyLayoutNode) {
            description = node.attributes["description"] ?? ""
            text = node.text
        }
    }

    struct Identity: Codable, Equatable {
        let window: String?
        let hostWindow: String?
        let accessibilityId: String?
        let windowBundle: String
        let bundle: String
        let id: String?
        let role: String
        let content: Content
        let rowContent: [Content]
    }

    struct Target: Codable {
        let aliases: Outline.Aliases
        let identity: Identity
        let frame: Outline.Frame
        let usable: Bool

        let path: [Int]
        let keyboard: Bool
    }

    struct HitRegion: Codable {
        let path: [Int]
        let frame: Outline.Frame
        let backgroundForKeyboard: Bool
    }

    let keyboardFrames: [Outline.Frame]
    let hitRegions: [HitRegion]
    let app: String
    let systemDialog: Bool
    let targets: [Target]

    func target(for alias: OutlineAliasResolver.Parsed) throws -> Target {
        let match = targets.first { target in
            switch alias {
            case .at(let index): return target.aliases.at == index
            case .list(let index, let scope):
                return target.aliases.list?.index == index && target.aliases.list?.scope == scope
            case .id: return false
            }
        }
        guard let match else { throw Self.staleError() }
        return match
    }

    static func staleError() -> HarmonyError {
        HarmonyError("The cached Harmony target cannot be confirmed at its saved point.",
                     hint: "Run describe-ui again and choose an unambiguous, visible, enabled target.")
    }

    func validate(_ saved: Target, point: (x: Int, y: Int), current: Self) throws {
        let identity = saved.identity
        guard app == current.app, systemDialog == current.systemDialog, saved.usable,
              identity.id != nil || !identity.content.description.isEmpty || !identity.content.text.isEmpty else { throw Self.staleError() }
        func checkHit(in snapshot: Self) throws {
            let candidates = snapshot.targets.filter {
                $0.usable && $0.identity == identity
            }
            guard candidates.count == 1, let target = candidates.first,
                  target.frame.containsHarmonyPoint(point), identity.id != nil || target.frame == saved.frame else { throw Self.staleError() }
            let onKeyboard = snapshot.keyboardFrames.contains { $0.containsHarmonyPoint(point) }
            guard target.keyboard || !onKeyboard else { throw Self.staleError() }
            // 祖先容器与目标共享点击路径。坐标上的其他输入接收者会造成歧义。
            for region in snapshot.hitRegions where region.frame.containsHarmonyPoint(point) {
                if target.keyboard && onKeyboard && region.backgroundForKeyboard { continue }
                guard target.path.starts(with: region.path) else { throw Self.staleError() }
            }
        }
        try checkHit(in: self)
        try checkHit(in: current)
        // 捕捉弹窗、覆盖层和同一位置替换的子控件。目标之外的时钟等变化不影响点击。
        func occupants(_ snapshot: Self) -> [Identity] {
            snapshot.targets.filter { $0.usable && $0.frame.containsHarmonyPoint(point) }.map(\.identity)
        }
        guard occupants(self) == occupants(current) else { throw Self.staleError() }
    }

    static func file(home: URL, server: String, serial: String) -> URL {
        func component(_ value: String) -> String {
            SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        return home.appendingPathComponent(".sim-use/harmony-aliases/v1")
            .appendingPathComponent(component(server)).appendingPathComponent(component(serial))
            .appendingPathComponent("last-outline.json")
    }
}

extension Outline.Frame {
    func containsHarmonyPoint(_ point: (x: Int, y: Int)) -> Bool {
        // 解码缓存可以包含任意 Int，使用差值溢出检测。
        let (dx, overflowX) = point.x.subtractingReportingOverflow(x)
        let (dy, overflowY) = point.y.subtractingReportingOverflow(y)
        return !overflowX && !overflowY && dx >= 0 && dx < width && dy >= 0 && dy < height
    }
}
