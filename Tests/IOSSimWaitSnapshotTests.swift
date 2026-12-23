// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import iOSSimBackend

private func duoInnerDisplay() throws -> SimulatorDisplay {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/display-topology/duo-open", withExtension: "json"))
    let output = DevicectlQueryOutput(terminationStatus: 0, stdout: try Data(contentsOf: url), stderr: Data())
    let topology = try #require(SimulatorDisplayTopologyProbe.classify(output).topology)
    return try #require(topology.activeIntegrated)
}

@Suite("ios wait — the snapshot is the one ui prints")
struct IOSSimWaitSnapshotTests {
    /// A rotated secondary display: the application root keeps the panel's
    /// portrait frame while the interface is 951 points wide.
    private func rotatedTree() throws -> [AccessibilityElement] {
        let json = """
        [{"type":"Application","AXLabel":"Settings","frame":{"x":0,"y":0,"width":669,"height":951},
          "children":[{"type":"Button","AXLabel":"Far Right","frame":{"x":800,"y":304,"width":100,"height":52}}]}]
        """
        return try JSONDecoder().decode([AccessibilityElement].self, from: Data(json.utf8))
    }

    @Test("on a rotated secondary display the interface size keeps an element beyond the root frame")
    func secondaryDisplayUsesInterfaceSize() throws {
        let snapshot = IOSSimWaitCommand.snapshot(
            tree: try rotatedTree(),
            routing: .secondary(try duoInnerDisplay()),
            interfaceSize: (width: 951, height: 669)
        )
        #expect(snapshot.entries.contains { $0.label == "Far Right" })
        #expect(snapshot.appLabel == "Settings")
    }

    @Test("on the main display the root frame decides, as in ui")
    func mainDisplayIgnoresInterfaceSize() throws {
        let snapshot = IOSSimWaitCommand.snapshot(
            tree: try rotatedTree(),
            routing: .main,
            interfaceSize: (width: 951, height: 669)
        )
        #expect(!snapshot.entries.contains { $0.label == "Far Right" })
    }
}
