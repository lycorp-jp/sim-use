// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import Foundation
import SimUseCore
import Testing

private func screen(_ type: String, _ orientation: String, id: Int = 1) -> String {
    """
        (\(id)) Screen:
            Screen ID: \(id)
            Unique ID: PurpleMain
            Screen Type: \(type)
            Mask URL: file:///Library/Developer/mask.pdf
            UI Orientation: \(orientation)

    """
}

private actor Counter {
    private(set) var count = 0
    func add() { count += 1 }
}

@Suite("Orientation from simctl")
struct SimctlOrientationTests {
    @Test("Each name", arguments: [
        ("Portrait", DisplayOrientation.portrait), ("Portrait Upside Down", .portraitUpsideDown),
        ("Landscape Left", .landscapeLeft), ("Landscape Right", .landscapeRight),
    ])
    func names(name: String, expected: DisplayOrientation) {
        #expect(SimctlOrientation.parse(screen("Integrated", name) + screen("TVOut", "Ambiguous", id: 2)) == expected)
    }

    @Test("Only integrated screens count, and they must agree")
    func screens() {
        let left = screen("Integrated", "Landscape Left")
        #expect(SimctlOrientation.parse(left + screen("CarPlay", "Ambiguous", id: 3)) == .landscapeLeft)
        #expect(SimctlOrientation.parse(left + screen("Integrated", "Ambiguous", id: 2)) == nil)
        #expect(SimctlOrientation.parse(screen("Integrated", "Ambiguous") + screen("Integrated", "Landscape Left", id: 2)) == nil)
        #expect(SimctlOrientation.parse(left + "Screen ID: 2\nScreen Type: Integrated\n") == nil)
        #expect(SimctlOrientation.parse(screen("TVOut", "Landscape Right", id: 2) + left) == .landscapeLeft)
        #expect(SimctlOrientation.parse(left + screen("Integrated", "Landscape Left", id: 2)) == .landscapeLeft)
        #expect(SimctlOrientation.parse(left + screen("Integrated", "Portrait", id: 2)) == nil)
        #expect(SimctlOrientation.parse(screen("Integrated", "Ambiguous")) == nil)
        #expect(SimctlOrientation.parse(screen("TVOut", "Portrait")) == nil)
        #expect(SimctlOrientation.parse("") == nil)
    }

    @Test("A slow or failing simctl is no answer")
    func noAnswer() async {
        let start = Date()
        #expect(await SimctlOrientation.read(udid: "x", executable: ["/bin/sh", "-c", "exec sleep 120"], timeout: 0.2) == nil)
        // Far from both 0.2 and 120: in the full parallel suite a task can wait many seconds for a thread.
        #expect(Date().timeIntervalSince(start) < 60)
        #expect(await SimctlOrientation.read(udid: "x", executable: ["/bin/sh", "-c", "exit 1"]) == nil)
    }

    @Test("simctl is asked only when CoreDevice does not report the rotation", arguments: [true, false])
    func order(isReported: Bool) async {
        let display = SimulatorDisplayTopologyProbe.display(from: [
            "displayId": 1, "primary": true, "nativeSize": [1206, 2622], "currentOrientation": isReported ? "rot270" : "unknown",
        ])!
        let monitor = SimulatorDisplayTopologyMonitor(
            probe: { _ in .available(SimulatorDisplayTopology(displays: [display], deviceOrientation: nil)) }, environment: [:]
        )
        let answer = await CoreDeviceOrientation.provider(udid: "x", monitor: monitor, simctl: { .landscapeLeft })()
        #expect(answer == (isReported ? .landscapeRight : .landscapeLeft))
        let noSimctl = await CoreDeviceOrientation.provider(udid: "x", monitor: monitor, simctl: { nil })()
        #expect(noSimctl == (isReported ? .landscapeRight : nil))

        let none = SimulatorDisplayTopologyMonitor(probe: { _ in .unavailable(reason: "unsupported") }, environment: [:])
        #expect(await CoreDeviceOrientation.provider(udid: "x", monitor: none, simctl: { .landscapeLeft })() == .landscapeLeft)
        #expect(await CoreDeviceOrientation.provider(udid: "x", monitor: none, simctl: { nil })() == nil)
    }

    @Test("A page without elements uses the reported side, and an answer that does not fit the screen is not used")
    @MainActor
    func blankPage() async {
        func calibrate(_ reported: DisplayOrientation?) async -> OrientationCalibration {
            await OrientationCalibrator.calibrate(
                native: NativePortraitSize(width: 402, height: 874), uiScreenSize: (width: 874, height: 402),
                discriminators: [], probe: { _ in nil }, logger: SimUseLogger(writeToStdErr: false), authoritative: { reported }
            )
        }
        let left = await calibrate(.landscapeLeft)
        #expect(left.orientation == .landscapeLeft)
        #expect(left.advisory == nil)
        for reported in [DisplayOrientation.portrait, nil] {
            let guessed = await calibrate(reported)
            #expect(guessed.orientation == .landscapeRight)
            #expect(guessed.advisory != nil)
        }
    }

    @Test("An answer without room for a smaller scene is not used")
    @MainActor
    func smallerScene() async {
        func calibrate(_ scene: (Double, Double), _ reported: DisplayOrientation, hint: Bool = false) async -> OrientationCalibration {
            let size = (width: scene.0, height: scene.1)
            return await OrientationCalibrator.calibrate(
                native: NativePortraitSize(width: 402, height: 874), uiScreenSize: hint ? nil : size, hint: hint ? size : nil,
                discriminators: [], probe: { _ in nil }, logger: SimUseLogger(writeToStdErr: false), authoritative: { reported }
            )
        }
        let wide = await calibrate((844, 402), .portrait)
        #expect(wide.orientation.swapsDimensions)
        #expect(wide.advisory != nil)
        #expect(await calibrate((844, 402), .landscapeLeft).orientation == .landscapeLeft)
        // Each query can wait for seconds.
        let queries = Counter()
        let unanswered = await OrientationCalibrator.calibrate(
            native: NativePortraitSize(width: 402, height: 874), uiScreenSize: (width: 844, height: 402),
            discriminators: [], probe: { _ in nil }, logger: SimUseLogger(writeToStdErr: false),
            authoritative: { await queries.add(); return nil }
        )
        #expect(unanswered.advisory != nil)
        #expect(await queries.count == 1)
        for reported in [DisplayOrientation.portrait, .landscapeLeft] {
            #expect(await calibrate((300, 300), reported).orientation == reported)
            #expect(await calibrate((844, 402), reported, hint: true).orientation == reported)
        }
    }
}
