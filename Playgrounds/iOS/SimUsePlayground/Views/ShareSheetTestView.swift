// SPDX-License-Identifier: Apache-2.0
import SwiftUI
import UIKit

/// Opens the system share sheet and shows the activity that the user picks.
/// Another process draws the controls of the sheet.
struct ShareSheetTestView: View {
    @State private var activity = "none"

    var body: some View {
        VStack(spacing: 20) {
            ShareButton { activity = $0 }
                .fixedSize()
            Text("Activity")
                .accessibilityIdentifier("share-activity")
                .accessibilityValue(activity)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding()
    }
}

private struct ShareButton: UIViewRepresentable {
    let completed: (String) -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle("Share", for: .normal)
        button.accessibilityIdentifier = "share-button"
        button.addAction(UIAction { [weak button] _ in
            guard let button else { return }
            let sheet = UIActivityViewController(activityItems: ["sim-use"], applicationActivities: nil)
            sheet.completionWithItemsHandler = { activity, _, _, _ in completed(activity?.rawValue ?? "closed") }
            sheet.popoverPresentationController?.sourceView = button
            button.window?.rootViewController?.present(sheet, animated: true)
        }, for: .touchUpInside)
        return button
    }

    func updateUIView(_ view: UIButton, context: Context) {}
}
