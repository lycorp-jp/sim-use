// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import Testing
@testable import iOSSimBackend
@testable import SimUseCore

struct IOSSimScrollRegionTests {
    @Test func findsTheSuggestionsOfTheKeyboard() throws {
        let json = #"""
        [{"type": "Application", "frame": {"x": 0, "y": 0, "width": 951, "height": 669}, "children": [
            {"type": "Button", "traits": ["Button"], "frame": {"x": 20, "y": 100, "width": 90, "height": 90}},
            {"type": "Button", "traits": ["AutoCorrectCandidate"], "frame": {"x": 100, "y": 610, "width": 200, "height": 44}},
            {"type": "Button", "traits": ["AutoCorrectCandidate"], "frame": {"x": 310, "y": 610, "width": 200, "height": 44}}
        ]}]
        """#
        let roots = try JSONDecoder().decode([AccessibilityElement].self, from: Data(json.utf8))
        let region = IOSSimScrollCommand.scrollRegion(in: roots)
        #expect(region.checkColumns)
        #expect(region.controlRoles.isSuperset(of: ["Button", "Link", "Cell", "CheckBox", "Slider"]))
        // 50 points more on each side, for "More suggestions".
        #expect(region.suggestions == [CGRect(x: 50, y: 610, width: 510, height: 44)])
        #expect(IOSSimScrollCommand.scrollRegion(in: []).suggestions.isEmpty)
    }
}
