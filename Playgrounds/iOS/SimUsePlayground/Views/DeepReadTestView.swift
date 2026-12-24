// SPDX-License-Identifier: Apache-2.0
import SwiftUI
import UIKit

/// Controls that an app gives completely only to a test client. The E2E suite
/// `DeepReadTests` checks that a read still finds the sign of each of them.
struct DeepReadTestView: View {
    enum Content: String {
        /// The month grid of the system.
        case date = "deep-read-date"
        /// An element with a name, no role and no children for normal clients.
        case group = "deep-read-group"
    }

    let content: Content

    var body: some View {
        Group {
            switch content {
            case .date: MonthGrid().frame(width: 340, height: 360)
            case .group: NamedGroup().frame(width: 340, height: 120)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding()
    }
}

private struct MonthGrid: UIViewRepresentable {
    func makeUIView(context: Context) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        // A fixed month has the same rows on each day of the test.
        picker.date = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 7, day: 15).date!
        return picker
    }

    func updateUIView(_ view: UIDatePicker, context: Context) {}
}

/// An accessibility element with a button in it, as React Native makes for a pressable card.
private struct NamedGroup: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let card = UIView()
        card.backgroundColor = .secondarySystemBackground
        card.isAccessibilityElement = true
        card.accessibilityLabel = "Card"
        let button = UIButton(type: .system)
        button.setTitle("Buy", for: .normal)
        button.accessibilityIdentifier = "card-buy"
        button.frame = CGRect(x: 20, y: 40, width: 120, height: 44)
        card.addSubview(button)
        return card
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
