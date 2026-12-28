// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

struct DeviceTextFailure: LocalizedError, HintProviding, CodeProviding {
    let code: String
    let errorDescription: String?
    let hint: String?

    init(_ code: String, _ message: String, _ hint: String = "Read the field with `sim-use ui` before any further input. Do not send the text again.") {
        self.code = code
        self.errorDescription = message
        self.hint = hint
    }
}

enum TextVerification: String, Codable {
    case matched, secure, unreadableWeb = "unreadable_web", skipped, timeout

    var message: String {
        switch self {
        case .matched: "Input sent. The field contains the expected change."
        case .secure: "Input sent, not verified: this is a secure field."
        case .unreadableWeb: "Input sent, not verified: the web field did not report its value."
        case .skipped: "Input sent, not verified (--no-wait)."
        case .timeout: "Input sent, not verified: the screen read timed out. Check the field before you continue."
        }
    }
}

/// Use the unabridged tree. Neither a visible keyboard nor a value elsewhere
/// on the screen identifies the field that is editing.
struct DeviceTextField {
    private let app: Int?
    private let field: AccessibilityElement
    private var secure: Bool { field.traits?.contains("SecureTextField") == true }

    // An empty native editor can omit its value. A missing web value
    // does not tell us whether the field was empty.
    private var value: String? {
        if field.traits?.contains("WebContent") == true { return field.AXValue }
        return field.AXValue ?? ""
    }

    init(_ roots: [AccessibilityElement]) throws {
        let editing = roots.flatMap { $0.flattened() }.filter {
            $0.traits?.contains("IsEditing") == true && $0.traits?.contains("TextEntry") == true
        }
        guard editing.count == 1, let target = editing.first, target.enabled == true else {
            throw DeviceTextFailure("text_focus", "Found \(editing.count) editing fields. Exactly one enabled field is required. Nothing was sent.",
                                    "Tap the intended field and check it with `sim-use ui`.")
        }
        app = roots.first?.pid
        field = target
    }

    private func sameTarget(_ other: Self) -> Bool {
        guard app != nil, app == other.app, field.pid != nil, field.pid == other.field.pid,
              field.type == other.field.type, secure == other.secure,
              field.normalizedUniqueId == other.field.normalizedUniqueId,
              let a = field.frame, let b = other.field.frame else { return false }
        // Identifiers can be absent on the web or shared by a whole SwiftUI screen.
        if let first = field.normalizedLabel, !first.isEmpty,
           let second = other.field.normalizedLabel, !second.isEmpty, first != second { return false }
        return a.x == b.x && a.y == b.y && a.width == b.width
    }

    func verify(_ roots: [AccessibilityElement], text: String, paste: Bool) throws -> TextVerification {
        if paste && Self.hasPastePrompt(roots) {
            throw DeviceTextFailure("paste_permission", "Command-V was sent. A paste permission prompt appeared.",
                "Inspect the prompt with `sim-use ui`. If appropriate, use `sim-use tap` on Allow Paste, then read the field. Do not run `paste` again.")
        }
        guard let after = try? Self(roots), sameTarget(after) else {
            throw DeviceTextFailure("outcome_unknown", "Input sent, but the same focused field could not be found.")
        }
        if secure { return .secure }
        guard let old = value, let new = after.value else { return .unreadableWeb }
        if Self.inserted(text, into: old, gives: new) { return .matched }
        let expected = old + text
        let first = zip(expected, new).prefix { $0 == $1 }.count + 1
        let hint = paste ? "Check the field and any permission prompt with `sim-use ui`. Do not paste again." :
            "Inspect the field with `sim-use ui` first. Some non-English keyboards insert a space between letters and digits. Switch to an English keyboard on the device or use `paste`."
        throw DeviceTextFailure("text_mismatch",
            "Input sent. Expected \(expected.count) characters, read \(new.count). First difference from an append at character \(first).", hint)
    }

    /// After an interrupted sequence, count only a confirmed prefix of the input.
    func prefixCount(_ roots: [AccessibilityElement], text: String) -> Int? {
        guard !secure, let old = value, let after = try? Self(roots), sameTarget(after),
              let new = after.field.AXValue else { return nil }
        let count = new.count - old.count
        guard (0...text.count).contains(count) else { return nil }
        return Self.inserted(String(text.prefix(count)), into: old, gives: new) ? count : nil
    }

    /// There is no selection range. The unchanged prefix and suffix bound
    /// every possible caret, including more than one for repeated characters.
    static func inserted(_ text: String, into old: String, gives new: String) -> Bool {
        guard new.utf8.count == old.utf8.count + text.utf8.count else { return false }
        if old.isEmpty || text.isEmpty { return (old + text).utf8.elementsEqual(new.utf8) }
        let prefix = zip(old.utf8, new.utf8).prefix { $0 == $1 }.count
        let suffix = zip(old.utf8.reversed(), new.utf8.reversed()).prefix { $0 == $1 }.count
        let start = old.utf8.count - suffix
        guard start <= prefix else { return false }
        let bytes = Data(new.utf8)
        return bytes.range(of: Data(text.utf8), in: start..<(prefix + text.utf8.count)) != nil
    }

    private static func hasPastePrompt(_ roots: [AccessibilityElement]) -> Bool {
        // This signal only changes the error. It never grants permission.
        let nodes = roots.flatMap { $0.flattened() }
        let source = nodes.contains { $0.normalizedLabel?.contains("dtpasteboardd") == true }
        let allow = nodes.contains {
            $0.type == "Button" && ["Allow Paste", "允许粘贴", "允許貼上", "ペーストを許可"].contains($0.normalizedLabel ?? "")
        }
        return source && allow
    }
}
