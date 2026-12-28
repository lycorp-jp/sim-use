// SPDX-License-Identifier: Apache-2.0
import SwiftUI

/// Direct launch only. Record a comparison with the test string, never the input.
struct DeviceTextView: View {
    private let expected = ProcessInfo.processInfo.environment["DEVICE_TEXT_EXPECTED"] ?? ""
    private let secure = ProcessInfo.processInfo.environment["DEVICE_TEXT_SECURE"] == "1"
    @State private var value = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack {
            Group {
                if secure { SecureField("", text: $value) }
                else { TextField("", text: $value) }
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
