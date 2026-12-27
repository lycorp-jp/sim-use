// SPDX-License-Identifier: Apache-2.0
import Foundation
import iOSDeviceBackend
import SimUseCore

/// One read of a physical device, in the forms that the commands use.
struct PhysicalScreen {
    let snapshot: DeviceScreenReader.Snapshot
    let roots: [AccessibilityElement]
    let outline: Outline

    init(_ snapshot: DeviceScreenReader.Snapshot, compactStatusBar: Bool = false) throws {
        self.snapshot = snapshot
        roots = try JSONDecoder().decode([AccessibilityElement].self, from: snapshot.elements)
        outline = OutlineFormatter.render(
            tree: roots,
            orientationTag: snapshot.orientation.flatMap { $0 == .portrait ? nil : $0.rawValue },
            compactStatusBar: compactStatusBar)
    }

    /// The alias table. The device does not name the app, so the process does.
    func payload(udid: String) -> OutlineCache.Payload {
        OutlineCache.makePayload(
            outline: outline, udid: udid, orientation: snapshot.orientation?.rawValue, processID: roots.first?.pid)
    }

    var waitSnapshot: WaitSnapshot {
        WaitSnapshot(appLabel: outline.appLabel, entries: outline.entries, isIncomplete: !snapshot.isComplete, digest: snapshot.digest)
    }

    /// Reads again after a failure until `end`: a page that changes or an app
    /// that starts can stop a read.
    static func retrying<T>(
        until end: ContinuousClock.Instant, pause: Duration = .milliseconds(250),
        where isRetryable: (Error) -> Bool = Self.isReadFailure, _ read: () async throws -> T
    ) async throws -> T {
        while true {
            do { return try await read() } catch where isRetryable(error) && ContinuousClock.now + pause < end {
                try await HostWait.poll(for: pause)
            }
        }
    }

    static func isReadFailure(_ error: Error) -> Bool {
        if let unavailable = error as? DeviceScreenReader.Unavailable { return unavailable.isFault }
        return (error as? DeviceReadError)?.code == "device_read_failed"
    }
}

extension DeviceScreenReader.Movement {
    /// The elements of a web page are not read completely after an action.
    var waitSnapshot: WaitSnapshot {
        WaitSnapshot(appLabel: appLabel, digest: digest, elementCount: count, isFinal: hasWebPage)
    }
}
