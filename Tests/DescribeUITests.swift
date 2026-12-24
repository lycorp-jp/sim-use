// SPDX-License-Identifier: Apache-2.0
import Testing
import Foundation

@Suite("Describe UI Command Surface Tests")
struct DescribeUICommandSurfaceTests {
    @Test("--point appears in describe-ui --help")
    func describeUIHelpIncludesPoint() async throws {
        let result = try await TestHelpers.runSimUseCommand("describe-ui --help")
        #expect(result.output.contains("--point <x,y>"))
    }

    @Test("--point appears in help describe-ui")
    func helpDescribeUIIncludesPoint() async throws {
        let result = try await TestHelpers.runSimUseCommand("help describe-ui")
        #expect(result.output.contains("--point <x,y>"))
    }

    @Test("Invalid --point format fails with guidance")
    func invalidPointFormatFails() async throws {
        // `--point` is a `CoordinatePair` (issue #25), so a malformed
        // value fails at parse time with ArgumentParser's standard
        // invalid-value diagnostic naming the flag.
        let result = try await TestHelpers.runSimUseCommandAllowFailure("describe-ui --udid invalid --point nope")
        #expect(result.exitCode != 0)
        #expect(result.output.contains("The value 'nope' is invalid for '--point <x,y>'"))
    }
}

@Suite("Describe UI Command Tests", .serialized, .enabled(if: isE2EEnabled))
struct DescribeUITests {
    @Test("Basic describe-ui --json returns a decodable tree")
    func basicDescribeUI() async throws {
        // Arrange
        try await TestHelpers.launchPlaygroundApp(to: "tap-test")

        // Act
        let uiState = try await TestHelpers.getUIState()

        // Assert - Should have basic structure (which means JSON was parsed successfully)
        #expect(uiState.type != "", "Root element should have a type")
    }
    
    @Test("Describe-ui captures UI hierarchy")
    func describeUIHierarchy() async throws {
        // Arrange
        try await TestHelpers.launchPlaygroundApp(to: "tap-test")
        
        // Act
        let uiState = try await TestHelpers.getUIState()
        
        // Assert - Should have basic structure
        #expect(uiState.type != "", "Root element should have a type")
        #expect(uiState.children != nil, "Root element should have children")
        #expect(uiState.children?.count ?? 0 > 0, "Should have at least one child element")
    }

    @Test("Describe-ui --point returns the targeted element")
    func describeUIAtPoint() async throws {
        let simulatorUDID = try TestHelpers.requireSimulatorUDID()
        try await TestHelpers.launchPlaygroundApp(to: "tap-test", simulatorUDID: simulatorUDID)

        let uiState = try await TestHelpers.getUIState(simulatorUDID: simulatorUDID)
        guard let backButton = UIStateParser.findElement(in: uiState, withIdentifier: "BackButton"),
              let frame = backButton.frame
        else {
            throw TestError.elementNotFound("BackButton with frame was not found in describe-ui output")
        }

        let centerX = frame.x + (frame.width / 2)
        let centerY = frame.y + (frame.height / 2)
        let point = "\(centerX),\(centerY)"

        let result = try await TestHelpers.runSimUseCommand(
            "describe-ui --json --point \(point)",
            simulatorUDID: simulatorUDID
        )

        let roots = try UIStateParser.parseDescribeUIRoots(result.output)
        #expect(roots.count == 1, "Point-based describe-ui should return a single top-level element")

        let targetedElement = try #require(roots.first)
        let targetedFrame = try #require(targetedElement.frame)

        #expect(targetedElement.identifier == "BackButton")
        // Duo can expose an unnamed side-bar element instead of a
        // navigation-bar button. Compare with this device's fetched tree.
        #expect(targetedElement.label == backButton.label)
        #expect(targetedElement.type == backButton.type)
        #expect(targetedElement.role == backButton.role)
        #expect(targetedElement.roleDescription == "back button")
        #expect(targetedElement.enabled == true)
        #expect(targetedElement.contentRequired == false)
        #expect(targetedElement.title == nil)
        #expect(targetedElement.helpText == nil)
        #expect(targetedElement.subrole == nil)
        #expect(targetedElement.AXFrame == backButton.AXFrame)
        #expect(targetedElement.children?.isEmpty == true)
        #expect(targetedElement.customActions?.isEmpty == true)
        #expect(targetedFrame.x == frame.x)
        #expect(targetedFrame.y == frame.y)
        #expect(targetedFrame.width == frame.width)
        #expect(targetedFrame.height == frame.height)
    }

    /// On an iPhone with a Dynamic Island, the island is its own child while
    /// Control Center is open (#160).
    @Test("Describe-ui reads the screen while Control Center is open")
    func describeUIWithControlCenter() async throws {
        let udid = try TestHelpers.requireSimulatorUDID()
        try await TestHelpers.launchPlaygroundApp(to: "tap-test", simulatorUDID: udid)
        let app = try await TestHelpers.getUIState(simulatorUDID: udid)
        let width = try #require(app.frame).width

        // Its own read of the screen would hide which command failed.
        try await TestHelpers.runSimUseCommand(
            "swipe --start-x \(width - 32) --start-y 2 --end-x \(width - 32) --end-y 500 --duration 0.4 --no-wait",
            simulatorUDID: udid
        )
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let open = try await TestHelpers.runSimUseCommandAllowFailure("describe-ui --json", simulatorUDID: udid)
        try await TestHelpers.runSimUseCommand("button home --no-wait", simulatorUDID: udid)

        #expect(open.exitCode == 0, "\(open.output)")
        let roots = try UIStateParser.parseDescribeUIRoots(open.output)
        #expect(roots.contains { $0.children?.isEmpty == false }, "The screen has no elements")
        #expect(UIStateParser.findElement(in: roots, withIdentifier: "BackButton") == nil, "Control Center did not open")
        #expect(roots.reduce(0) { $0 + islands(in: $1) } <= 1)
    }

    private func islands(in element: UIElement) -> Int {
        (element.label?.hasPrefix("Dynamic Island") == true ? 1 : 0)
            + (element.children ?? []).reduce(0) { $0 + islands(in: $1) }
    }
}
