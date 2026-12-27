// SPDX-License-Identifier: Apache-2.0
//
//  BaselineScreen.swift
//  SimUsePlayground
//
//  The screens of e2e/baseline. A new scene needs an entry here and one in
//  e2e/baseline/scenes.json.

import SwiftUI

struct BaselineScreen: View {
    /// (screen, title, description), as the main menu shows them.
    static let menu: [(String, String, String)] = [
        ("baseline-small-icons", "Small Icons", "Icon sizes and containers that hide their children"),
        ("baseline-crowded-group", "Crowded Group", "More hidden children than one read can search"),
        ("baseline-dense-controls", "Dense Controls", "Small links and buttons that are close together"),
        ("baseline-dense-controls-scrolled", "Dense Controls, Scrolled", "The same controls at the end of the scroll view"),
        ("baseline-images", "Images", "Images with and without a name, alone and in cards"),
        ("baseline-images-scrolled", "Images, Scrolled", "The same images at the end of the scroll view"),
        ("baseline-reorder", "Reorder", "Buttons that trade places after the reading"),
        ("baseline-keypad", "Keypad", "A keypad that the app draws in the window of the keyboard")
    ] + BaselineOverlay.allCases.map { overlay in
        ("baseline-\(overlay.rawValue)", "Overlay: \(overlay.rawValue)", "Buttons in an overlay and behind it")
    }

    let name: String

    var body: some View {
        if name == "baseline-web" {
            BaselineWebScene()
                .navigationBarTitleDisplayMode(.inline)
        } else if let make = Self.scene(name) {
            BaselineSceneView(make: make)
                .ignoresSafeArea()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(["baseline-capture", "baseline-touch-record"].contains(name) ? .hidden : .automatic, for: .navigationBar)
        } else {
            Text("Screen not found")
        }
    }

    private static func scene(_ name: String) -> (() -> BaselineSceneController)? {
        switch name {
        case "baseline-small-icons": { SmallIconsSceneController() }
        case "baseline-crowded-group": { CrowdedGroupSceneController() }
        case "baseline-dense-controls": { DenseControlsSceneController(scrolled: false) }
        case "baseline-dense-controls-scrolled": { DenseControlsSceneController(scrolled: true) }
        case "baseline-images": { ImagesSceneController(scrolled: false) }
        case "baseline-images-scrolled": { ImagesSceneController(scrolled: true) }
        case "baseline-reorder": { ReorderSceneController() }
        case "baseline-capture": { CaptureSceneController(scene: "capture") }
        case "baseline-keypad": { KeypadSceneController() }
        case "baseline-touch-record": { TouchRecordSceneController(scene: "touch-record") }
        default:
            BaselineOverlay(rawValue: name.replacingOccurrences(of: "baseline-", with: "")).map { overlay in
                { OverlaySceneController(overlay) }
            }
        }
    }
}

/// Hosts a baseline scene in the Playground's navigation.
private struct BaselineSceneView: UIViewControllerRepresentable {
    let make: () -> BaselineSceneController

    func makeUIViewController(context: Context) -> BaselineSceneController { make() }
    func updateUIViewController(_ controller: BaselineSceneController, context: Context) {}
}
