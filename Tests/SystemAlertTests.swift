// SPDX-License-Identifier: Apache-2.0
@testable import iOSSimBackend
import SimUseCore
import Testing

@Suite("A system alert in front of a launched app")
struct SystemAlertTests {
    private func entry(_ role: String, _ label: String, id: String? = nil) -> Outline.Entry {
        Outline.Entry(
            aliases: Outline.Aliases(at: 1), role: role, label: label,
            frame: Outline.Frame(x: 0, y: 0, width: 10, height: 10),
            region: Outline.Region(kind: "content"), states: [], uniqueId: id)
    }

    @Test("the icons of the home screen have their label as identifier, the buttons of an alert do not")
    func alertOrHome() {
        let bar = entry("StaticText", "9:41")
        let alert = [bar, entry("StaticText", "Allow “Maps” to use your location?"), entry("Button", "Allow Once"), entry("Button", "Don’t Allow")]
        let contacts = [bar, entry("Button", "Don’t Allow", id: "kTCCServiceAddressBook-deny-button"), entry("Button", "Continue", id: "kTCCServiceAddressBook-learn-more-button")]
        let home = [bar, entry("Button", "Calendar", id: "Calendar"), entry("Slider", "Search", id: "spotlight-pill")]
        #expect(IOSSimActionSettle.isSystemAlert(app: "com.apple.springboard", entries: alert))
        #expect(IOSSimActionSettle.isSystemAlert(app: "com.apple.springboard", entries: contacts))
        #expect(!IOSSimActionSettle.isSystemAlert(app: "com.apple.springboard", entries: home))
        // The home screen can be read before its icons are there.
        #expect(!IOSSimActionSettle.isSystemAlert(app: "com.apple.springboard", entries: [bar]))
        // The app that was in front before the launch.
        #expect(!IOSSimActionSettle.isSystemAlert(app: "com.apple.Preferences", entries: alert))
    }
}
