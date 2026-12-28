// SPDX-License-Identifier: Apache-2.0
import SwiftUI
import UIKit

/// Direct launch only. Record a comparison with the test string, never the input.
struct DeviceTextView: View {
    private let expected = ProcessInfo.processInfo.environment["DEVICE_TEXT_EXPECTED"] ?? ""
    private let secure = ProcessInfo.processInfo.environment["DEVICE_TEXT_SECURE"] == "1"
    private let placeholder = ProcessInfo.processInfo.environment["DEVICE_TEXT_PLACEHOLDER"] ?? ""
    private let hidden = ProcessInfo.processInfo.environment["DEVICE_TEXT_HIDDEN"] == "1"
    @State private var value = ProcessInfo.processInfo.environment["DEVICE_TEXT_INITIAL"] ?? ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack {
            Group {
                if hidden { HiddenField(placeholder: placeholder, text: $value).frame(height: 44) }
                else if secure { SecureField(placeholder, text: $value) }
                else { TextField(placeholder, text: $value) }
            }
            .textFieldStyle(.roundedBorder)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.asciiCapable)
            .accessibilityIdentifier("device-text-field")
            .focused($editing)
            .onChange(of: value) { _, _ in record() }
            Button("End editing") { editing = false }
                .padding(.top, 64)
            Spacer()
        }
        .padding()
        .onAppear { record(); editing = true }
    }

    private func record() {
        let folder = URL.documentsDirectory.appending(path: "baseline")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let matches = value.utf8.elementsEqual(expected.utf8)
        try? Data("{\"matches\":\(matches)}\n".utf8).write(to: folder.appending(path: "text.jsonl"), options: .atomic)
    }
}

/// A search bar that hides its text field: assistive technology sees one
/// element with the text of the field, and the clear button in front of it. The
/// field gets narrower when the button appears.
private struct HiddenField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String

    func makeUIView(context: Context) -> UIView {
        let bar = SearchBar()
        bar.field.placeholder = placeholder
        bar.field.text = text
        bar.onChange = { text = $0 }
        let parent = UIView()
        bar.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        parent.addSubview(bar)
        parent.accessibilityElements = [bar, bar.clear]
        return parent
    }

    func updateUIView(_ view: UIView, context: Context) {}

    final class SearchBar: UIView {
        let field = UITextField()
        var onChange: (String) -> Void = { _ in }
        let clear = UIButton(type: .close)

        init() {
            super.init(frame: .zero)
            backgroundColor = .secondarySystemBackground
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.keyboardType = .asciiCapable
            field.addAction(UIAction { [weak self] _ in self?.changed() }, for: .editingChanged)
            clear.accessibilityLabel = "Clear"
            clear.addAction(UIAction { [weak self] _ in
                self?.field.text = ""
                self?.changed()
            }, for: .touchUpInside)
            addSubview(field)
            addSubview(clear)
            isAccessibilityElement = true
            accessibilityLabel = "Hidden field"
            accessibilityTraits = .searchField
        }

        required init?(coder: NSCoder) { nil }

        override var accessibilityValue: String? {
            get { field.text }
            set {}
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { DispatchQueue.main.async { self.field.becomeFirstResponder() } }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            clear.isHidden = field.text?.isEmpty != false
            clear.frame = CGRect(x: bounds.maxX - 40, y: 6, width: 32, height: 32)
            field.frame = CGRect(x: 12, y: 0, width: bounds.width - (clear.isHidden ? 24 : 60), height: bounds.height)
        }

        private func changed() {
            setNeedsLayout()
            onChange(field.text ?? "")
        }
    }
}
