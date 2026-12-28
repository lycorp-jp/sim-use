// SPDX-License-Identifier: Apache-2.0
import ArgumentParser
import Foundation
import SimUseCore

/// Parses an `"x,y"` coordinate string into an integer point. Used by
/// the `--from` / `--to` / `--center` flags on the Android swipe and
/// scroll commands. Module-internal so the Swift access level keeps
/// the helper out of the public API surface.
func parsePoint(_ raw: String, flag: String) throws -> (Int, Int) {
    let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    guard parts.count == 2,
          let x = Int(parts[0]),
          let y = Int(parts[1])
    else {
        throw ValidationError("\(flag) must be in the form x,y (integers, pixels)")
    }
    return (x, y)
}

/// Resolves a tap target either by alias (`@N`/`#N`/`#<id>`),
/// coordinate (`-x`/`-y`), or selector flags. Only numbered aliases use
/// the cached outline. Private reads never replace its numbering.
public enum AndroidTargetResolver {

    public struct Target {
        public let x: Int
        public let y: Int
        public let description: String
    }

    public enum ResolveError: LocalizedError, Equatable {
        case noAddress

        public var errorDescription: String? {
            switch self {
            case .noAddress:
                return "Need at least one of: positional alias (@N / #N), -x/-y coordinate, or a selector flag (--id/--label/--value/…)."
            }
        }
    }

    public static func resolve(
        udid: String,
        alias: String?,
        x: Int?, y: Int?,
        selector: AndroidSelector,
        controller: AndroidDeviceController
    ) throws -> Target {
        if let x, let y {
            return Target(x: x, y: y, description: "coord")
        }

        if let alias, !alias.isEmpty {
            do {
                let (_, entry, cached) = try OutlineAliasResolver.resolveWithPayload(alias, udid: udid)
                let verification = AliasVerification(target: entry, cached: cached)
                let live: OutlineCache.Payload
                do {
                    let frame = try controller.observe(serial: udid)
                    live = OutlineCache.makePayload(outline: frame.outline, udid: udid, appPackage: frame.root.package)
                } catch let refusal as CodedFailure {
                    throw refusal
                } catch {
                    throw AliasVerification.Failure("live read failed: \(error.localizedDescription)")
                }
                let match = try verification.resolve(in: live)
                return Target(x: match.x, y: match.y, description: "alias \(alias) → \(match.role) \"\(match.label)\"")
            } catch OutlineAliasResolver.ResolutionError.idNotCacheable(let uniqueId) {
                let result = try controller.describeUI(serial: udid, includeRaw: false, writeCache: false)
                return try resolveIDAlias(
                    uniqueId: uniqueId,
                    selector: selector,
                    entries: result.entries,
                    screen: result.screen
                )
            }
        }

        if !selector.isEmpty {
            // Drive a fresh describe-ui so selector matches against the
            // current screen (cache may be stale). The `screen` field
            // doubles as the reference frame for resolving relative
            // bounds in `selector.frame` — `minY=0.5r` on a 2400-tall
            // display means "y ≥ 1200" only once we know the height.
            let result = try controller.describeUI(serial: udid, includeRaw: false, writeCache: false)
            let entry = try AndroidSelectorResolver.resolve(
                selector: selector,
                entries: result.entries,
                screen: result.screen
            )
            let cx = entry.frame.x + entry.frame.width / 2
            let cy = entry.frame.y + entry.frame.height / 2
            return Target(x: cx, y: cy, description: "selector → \(entry.role) \"\(entry.label)\"")
        }

        throw ResolveError.noAddress
    }

    /// Pure-data helper for the `#<id>` alias path so it can be unit
    /// tested without spinning up an `AndroidDeviceController`. The
    /// caller (the live `resolve(...)` above) fetches `entries` /
    /// `screen` from a fresh describe-ui; tests plant a synthetic list.
    /// Layering `uniqueId` onto the caller's selector preserves any
    /// `--element-type` / `--frame` narrowers passed alongside the
    /// alias — same shape as iOS's `IOSSimTapCommand` `.id` branch.
    static func resolveIDAlias(
        uniqueId: String,
        selector: AndroidSelector,
        entries: [Outline.Entry],
        screen: Outline.Frame?
    ) throws -> Target {
        var idSelector = selector
        idSelector.id = uniqueId
        let entry = try AndroidSelectorResolver.resolve(
            selector: idSelector,
            entries: entries,
            screen: screen
        )
        let cx = entry.frame.x + entry.frame.width / 2
        let cy = entry.frame.y + entry.frame.height / 2
        return Target(
            x: cx,
            y: cy,
            description: "alias #\(uniqueId) → \(entry.role) \"\(entry.label)\""
        )
    }

}