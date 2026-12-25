// SPDX-License-Identifier: Apache-2.0
import AccessibilityPlatformTranslation
import FBSimulatorControl
import Foundation
import SimUseCore

/// The client type of the accessibility requests that a task makes.
enum AccessibilityClientType {
    static let test: UInt64 = 4
    @TaskLocal static var current: UInt64 = 0
}

/// Reads the screen with `TranslatorClient`. The dictionaries have the shape
/// that the serializer of idb gave, so the code that uses them did not change.
extension FBSimulator {
    /// The tree of the frontmost application, as an array with one root.
    ///
    /// `includeRemoteContent` also looks for elements of other processes, with
    /// a grid of hit-tests. A grid costs many requests, so callers use it only
    /// when the plain tree is an empty shell (issue #64).
    ///
    /// `remoteSamplingRegion` is the region of the grid. Pass the portrait
    /// bounds of the hit-test canvas: the hit-test uses native-portrait axes
    /// (issue #34) in the UI point metric (`NativePortraitSize.uiMetric`). The
    /// default is the frame of the root, which is wrong when the app is rotated.
    ///
    /// `displayId` names the accessibility display (the CoreDevice display id;
    /// 0 is the main display) of the hit-tests. The tree is that of the
    /// frontmost app on any display.
    func legacyAccessibilityElements(
        includeRemoteContent: Bool = false,
        remoteSamplingRegion: CGRect? = nil,
        displayId: UInt32 = 0,
        includeRaw: Bool = true
    ) async throws -> AnyObject {
        OperationStats.count { $0.treeReads += 1 }
        return try await withTranslatorClient { client in
            let reader = AccessibilityTreeReader(includeRaw: includeRaw, read: client.values)
            var (root, tree) = try await frontmostApplication(of: client, display: displayId) { root in
                let tree = try reader.tree(from: root)
                return (tree, hasFrame: tree["AXFrame"] as? String != NSStringFromRect(.zero))
            }
            if includeRemoteContent {
                let region = remoteSamplingRegion ?? NSRectFromString(tree["AXFrame"] as? String ?? "")
                let found = try reader.remoteElements(
                    at: AccessibilityTreeReader.gridPoints(in: region), excluding: AccessibilityTreeReader.pids(in: tree).union([root.pid])
                ) { try client.hitTest($0, display: displayId) }
                tree["children"] = (tree["children"] as? [[String: Any]] ?? []) + found
            }
            return [tree] as AnyObject
        }
    }

    /// The frame of the frontmost application: the root size that the routing
    /// checks need, for two requests instead of a tree.
    func frontmostApplicationFrame(displayId: UInt32 = 0) async throws -> CGRect {
        OperationStats.count { $0.otherReads += 1 }
        return try await withTranslatorClient { client in
            try await frontmostApplication(of: client, display: displayId) { root in
                let frame = AccessibilityTreeReader.frame(in: try client.values([.frame], of: root) ?? [:])
                return (frame, hasFrame: frame != .zero)
            }.value
        }
    }

    /// The element at `point`, which is in the unrotated points of display
    /// `displayId` (0 is the main display).
    func legacyAccessibilityElement(at point: CGPoint, nestedFormat: Bool, displayId: UInt32 = 0, includeRaw: Bool = false) async throws -> AnyObject {
        OperationStats.count { $0.pointReads += 1 }
        return try await withTranslatorClient { client in
            guard let element = try client.hitTest(point, display: displayId) else { throw FBAccessibilityError.noTranslationObject }
            return try AccessibilityTreeReader(includeRaw: includeRaw, read: client.values).element(element, nested: nestedFormat) as AnyObject
        }
    }

    private func withTranslatorClient<T>(_ body: (TranslatorClient) async throws -> T) async throws -> T {
        guard state == .booted else { throw FBAccessibilityError.simulatorNotBooted(description: "\(self)") }
        try FBSimulatorControlFrameworkLoader.accessibilityFrameworks.loadPrivateFrameworks(logger)
        let client = TranslatorClient(device: device, clientType: AccessibilityClientType.current)
        return try await AccessibilityRead.requests(udid: udid) { try await body(client) }
    }

    private func frontmostApplication<T>(
        of client: TranslatorClient, display: UInt32, read: (AXPTranslationObject) throws -> (T, hasFrame: Bool)
    ) async throws -> (root: AXPTranslationObject, value: T) {
        let found = try await FrontmostApplicationReader.read(
            find: { try client.frontmostApplication(display: display) },
            read: read,
            recover: {
                do {
                    try await accessibilityElementForFrontmostApplication().close()
                } catch {
                    throw FrontmostAccessibilityError.mapping(error, udid: udid)
                }
            }
        )
        guard let found else { throw FrontmostAccessibilityError(udid: udid) }
        return found
    }
}

enum FrontmostApplicationReader {
    /// Finds the frontmost application and reads it. Nil when there is none.
    ///
    /// After a crash of SpringBoard, the accessibility bridge of the simulator
    /// can stay bound to the dead process: it gives no application, or one
    /// without a frame. idb finds this state, restarts the bridge or says what
    /// is wrong. So in that case idb looks first (`recover`), and then the read
    /// is repeated one time.
    static func read<Root, Value>(
        find: () throws -> Root?, read: (Root) throws -> (Value, hasFrame: Bool), recover: () async throws -> Void
    ) async throws -> (root: Root, value: Value)? {
        if let root = try find() {
            let (value, hasFrame) = try read(root)
            if hasFrame { return (root, value) }
        }
        try await recover()
        return try find().map { ($0, try read($0).0) }
    }
}

/// Replaces idb's `noTranslationObject` on the frontmost-tree fetch. idb's
/// text blames an invalid point or a fullscreen dialog, which applies only
/// to point queries. On the frontmost path, with SpringBoard alive (idb
/// re-labels a dead SpringBoard itself), the usual cause is a stale
/// CoreSimulatorBridge: point queries still resolve, the frontmost query
/// returns nil on every screen, and only a bridge restart recovers it.
///
/// The description keeps idb's leading sentence on purpose:
/// `DaemonErrorKind.classify` matches it to retry once after a fresh boot,
/// when the same nil is genuinely transient.
public struct FrontmostAccessibilityError: LocalizedError, HintProviding, Equatable {
    public let udid: String

    public init(udid: String) {
        self.udid = udid
    }

    public var errorDescription: String? {
        "No translation object returned for simulator \(udid) for the frontmost application. " +
            "The simulator's accessibility bridge reported no frontmost application; no screen point was involved."
    }

    public var hint: String? {
        "If the simulator booted only a moment ago, wait a few seconds and retry. " +
            "If the error continues while the simulator responds normally (`screenshot` works, `ui --point` returns elements), " +
            "the simulator's accessibility bridge is stale. Restart it with " +
            "`xcrun simctl spawn \(udid) launchctl stop com.apple.CoreSimulator.bridge` " +
            "(launchd starts it again at once), then retry. " +
            "Other tools that use this simulator lose accessibility for a moment during the restart."
    }

    /// `noTranslationObject` becomes this error; every other error passes through.
    static func mapping(_ error: Error, udid: String) -> Error {
        if case FBAccessibilityError.noTranslationObject = error {
            return FrontmostAccessibilityError(udid: udid)
        }
        return error
    }
}
