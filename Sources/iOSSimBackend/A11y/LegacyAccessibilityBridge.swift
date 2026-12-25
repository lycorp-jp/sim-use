// SPDX-License-Identifier: Apache-2.0
import Foundation
import FBSimulatorControl
import SimUseCore

/// Legacy-shaped wrappers over the typed `FBAccessibilityElement` API.
///
/// Upstream idb replaced the dictionary-returning accessibility calls with an
/// opaque element handle plus an explicit serialize step. The serializer's
/// output shapes are unchanged (frontmost tree → array of dictionaries, point
/// query → single dictionary — "mirror the old SimulatorBridge implementation
/// for downstream compatibility" per upstream), so the whole downstream
/// pipeline (serialization, collapsed-children recovery, orientation
/// calibration) keeps consuming the same raw structures through these
/// wrappers.
extension FBSimulator {

    /// The frontmost application's accessibility tree, in the same shape the
    /// pre-Swiftification `accessibilityElements(withNestedFormat:)` returned:
    /// an array of dictionaries (a single root for the nested format).
    ///
    /// `includeRemoteContent` opts into upstream's coverage-grid discovery
    /// of elements owned by other processes (grid hit-testing over screen
    /// regions the frontmost tree does not cover). Off by default: on a
    /// healthy full-coverage tree it probes nothing, but on sparse (yet
    /// perfectly valid) trees it burns a grid of hit-test XPCs — callers
    /// enable it only when the plain fetch came back as an empty shell
    /// (issue #64).
    ///
    /// `remoteSamplingRegion` overrides upstream's default sampling region
    /// (the root's UI-space frame). Pass the hit-test canvas's portrait
    /// bounds: the grid points feed the point hit-test, which runs on
    /// native-portrait AXES (issue #34) in the UI point METRIC
    /// (`NativePortraitSize.uiMetric`), so a rotated UI-space region
    /// samples the wrong band, and a pixels/scale region leaves a
    /// downscaled panel's right/bottom edge unsampled.
    ///
    /// `displayId` names the accessibility display (the CoreDevice display
    /// id; 0 is the main display) — the display the remote-content grid
    /// probes run on. The tree itself follows the frontmost app either way.
    func legacyAccessibilityElements(
        nestedFormat: Bool,
        includeRemoteContent: Bool = false,
        remoteSamplingRegion: CGRect? = nil,
        displayId: UInt32 = 0,
        includeRaw: Bool = true
    ) async throws -> AnyObject {
        OperationStats.count { $0.treeReads += 1 }
        return try await PlatformElementStore.withStore {
            let element: FBAccessibilityElement
            do {
                element = try await accessibilityElementForFrontmostApplication(displayId: displayId)
            } catch {
                throw FrontmostAccessibilityError.mapping(error, udid: udid)
            }
            defer { element.close() }
            let options = LegacyAccessibilityRequestBuilder.options(
                nestedFormat: nestedFormat,
                includeRemoteContent: includeRemoteContent,
                remoteSamplingRegion: remoteSamplingRegion,
                includeRaw: includeRaw
            )
            let response = try element.serialize(with: options)
            return response.elements as AnyObject
        }
    }

    /// The frontmost application's frame, without serializing its tree —
    /// the root size the routing checks need, for a few milliseconds
    /// instead of a tree fetch. Follows the frontmost app like
    /// `legacyAccessibilityElements`.
    func frontmostApplicationFrame(displayId: UInt32 = 0) async throws -> CGRect {
        OperationStats.count { $0.otherReads += 1 }
        return try await PlatformElementStore.withStore {
            let element = try await accessibilityElementForFrontmostApplication(displayId: displayId)
            defer { element.close() }
            return try element.frame()
        }
    }

    /// The accessibility element at `point`, in the same single-dictionary
    /// shape the pre-Swiftification `accessibilityElement(at:nestedFormat:)`
    /// returned. `point` is in the unrotated points of display `displayId`
    /// (0 is the main display).
    func legacyAccessibilityElement(at point: CGPoint, nestedFormat: Bool, displayId: UInt32 = 0, includeRaw: Bool = false) async throws -> AnyObject {
        OperationStats.count { $0.pointReads += 1 }
        return try await PlatformElementStore.withStore {
            let element = try await accessibilityElement(at: point, displayId: displayId)
            defer { element.close() }
            let response = try element.serialize(with: LegacyAccessibilityRequestBuilder.pointOptions(nestedFormat: nestedFormat, includeRaw: includeRaw))
            return response.elements as AnyObject
        }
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

/// Options assembly for the legacy tree fetch, factored out so the
/// remote-retry request contract stays unit-testable without a
/// simulator.
enum LegacyAccessibilityRequestBuilder {
    /// Only the raw tree of `ui --json` shows these. Most of them cost one request each.
    private static let rawOnlyKeys: Set<FBAXKeys> = [
        .title, .help, .customActions, .roleDescription, .subrole, .contentRequired,
    ]

    /// A hit-test needs no activation point.
    static func pointOptions(nestedFormat: Bool, includeRaw: Bool) -> FBAccessibilityRequestOptions {
        var options = FBAccessibilityRequestOptions(nestedFormat: nestedFormat)
        if !includeRaw { options.keys = FBAXKeys.defaultSet.subtracting(rawOnlyKeys) }
        return options
    }

    static func options(
        nestedFormat: Bool,
        includeRemoteContent: Bool,
        remoteSamplingRegion: CGRect?,
        includeRaw: Bool = true
    ) -> FBAccessibilityRequestOptions {
        var options = FBAccessibilityRequestOptions(nestedFormat: nestedFormat)
        // The centre of a frame is not always where a touch activates the
        // element: a row that hosts a switch answers only on the switch.
        let full = FBAXKeys.defaultSet.union([.activationPoint])
        options.keys = includeRaw ? full : full.subtracting(rawOnlyKeys)
        if includeRemoteContent {
            // Deliberately WITHOUT collectFrameCoverage: the coverage grid
            // is created and filled with UI-space frames while its
            // isFilled gate consumes the discovery grid's
            // portrait-axes sample points — under rotation a
            // discovered element's UI frame would shadow a numerically
            // overlapping but visually unrelated portrait-axes band,
            // skipping later sample points. On the only path that runs
            // discovery (an empty shell) the gate's upside is zero anyway:
            // the grid starts empty, so it can never save a probe — it
            // can only mis-skip one. Duplicate hits are already collapsed
            // by upstream's frame-key dedup, which compares UI-space
            // frames against UI-space frames.
            var remote = FBAccessibilityRemoteContentOptions()
            if let remoteSamplingRegion {
                remote.region = remoteSamplingRegion
            }
            options.remoteContentOptions = remote
        }
        return options
    }
}
