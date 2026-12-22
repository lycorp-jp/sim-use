// SPDX-License-Identifier: Apache-2.0
//
//  DenseControlsScene.swift
//  SimUsePlayground
//
//  Small text links, small buttons that are close together or touch, native
//  controls, and list rows with several small actions. All of them are
//  ordinary accessibility elements: the scene measures the names, the frames
//  and above all which neighbour a tap reaches.

import UIKit

final class DenseControlsSceneController: BaselineScrollSceneController, UITextViewDelegate {
    private static let rowCount = 16

    private let segments = UISegmentedControl(items: ["Day", "Week", "Month"])

    init(scrolled: Bool) { super.init(scene: "dense-controls", scrolled: scrolled) }

    override func buildContent() -> CGFloat {
        var y: CGFloat = 8
        for size in 10...12 {
            links(size: size, y: y)
            y += 24
        }
        paragraph(CGRect(x: 0, y: y, width: Self.contentWidth, height: 36))
        y += 44
        y = pairs(y: y)
        nativeControls(y: y)
        y += 48
        for index in 0..<Self.rowCount {
            row(index, y: y)
            y += 48
        }
        return y
    }

    /// Links as separate buttons that are as large as their text.
    private func links(size: Int, y: CGFloat) {
        var x: CGFloat = 0
        for word in ["Terms", "Privacy", "Help"] {
            let name = "\(word) \(size)"
            let link = textButton(name, size: CGFloat(size), color: .link)
            // `sizeToFit` on the button adds points above and below the text.
            let text = link.titleLabel!.intrinsicContentSize
            link.frame = CGRect(x: x, y: y, width: text.width.rounded(.up), height: text.height.rounded(.up))
            x = link.frame.maxX + 8
            add(link, id: "link-\(word.lowercased())-\(size)", name: name, tags: ["link", "size-\(size)"])
        }
    }

    /// Links inside a text, which have no view of their own.
    private func paragraph(_ frame: CGRect) {
        let text = UITextView(frame: frame)
        text.isEditable = false
        text.isScrollEnabled = false
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.delegate = self
        let string = NSMutableAttributedString(
            string: "By signing up you agree to the License and to the Cookies of this app.",
            attributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.label])
        for word in ["License", "Cookies"] {
            let range = (string.string as NSString).range(of: word)
            let id = "inline-\(word.lowercased())"
            string.addAttribute(.link, value: URL(string: "baseline:\(id)")!, range: range)
            registerPart(of: text, rect: { [unowned text] in
                let layout = text.layoutManager
                let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                return layout.boundingRect(forGlyphRange: glyphs, in: text.textContainer)
            }, id: id, name: word, role: "link", tags: ["link", "inline"])
        }
        text.attributedText = string
        content.addSubview(text)
    }

    func textView(_ textView: UITextView, primaryActionFor item: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = item.content else { return nil }
        return UIAction { [weak self] _ in
            self?.recordTouch(url.absoluteString.replacingOccurrences(of: "baseline:", with: ""))
        }
    }

    /// Two buttons with 0 to 24 pt between them.
    private func pairs(y: CGFloat) -> CGFloat {
        for (index, gap) in [0, 2, 4, 8, 16, 24].enumerated() {
            let origin = CGPoint(x: CGFloat(index % 3) * 116, y: y + CGFloat(index / 3) * 28)
            for (side, word) in ["Edit", "Drop"].enumerated() {
                let name = "\(word) \(gap)"
                let button = textButton(name, size: 10, color: .label)
                button.backgroundColor = side == 0 ? .systemGray4 : .systemGray5
                button.frame = CGRect(x: origin.x + CGFloat(side * (38 + gap)), y: origin.y, width: 38, height: 18)
                add(button, id: "pair-\(word.lowercased())-\(gap)", name: name, tags: ["pair", "gap-\(gap)"])
            }
        }
        return y + 64
    }

    private func nativeControls(y: CGFloat) {
        let toggle = UISwitch()
        toggle.frame.origin = CGPoint(x: 0, y: y)
        toggle.accessibilityLabel = "Wi-Fi"
        toggle.accessibilityIdentifier = "switch"
        content.addSubview(toggle)
        register(toggle, id: "switch", name: "Wi-Fi", role: "switch", on: .valueChanged, tags: ["native"])

        // The control does not keep a selection, so each tap is a change.
        segments.isMomentary = true
        segments.frame = CGRect(x: 100, y: y, width: 240, height: 32)
        segments.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            recordTouch("segment-\(segments.selectedSegmentIndex)")
        }, for: .valueChanged)
        content.addSubview(segments)
        for index in 0..<segments.numberOfSegments {
            registerPart(of: segments, rect: { [unowned segments] in
                let width = segments.bounds.width / CGFloat(segments.numberOfSegments)
                return CGRect(x: CGFloat(index) * width, y: 0, width: width, height: segments.bounds.height)
            }, id: "segment-\(index)", name: segments.titleForSegment(at: index) ?? "", role: "button", tags: ["native"])
        }
    }

    /// A title and three 16 pt actions with 6 pt between them.
    private func row(_ index: Int, y: CGFloat) {
        let row = UIView(frame: CGRect(x: 0, y: y, width: Self.contentWidth, height: 44))
        row.backgroundColor = .secondarySystemBackground
        content.addSubview(row)
        let title = UILabel(frame: CGRect(x: 8, y: 12, width: 200, height: 20))
        title.text = "Row \(index)"
        title.font = .systemFont(ofSize: 14)
        title.accessibilityIdentifier = "row-\(index)-title"
        row.addSubview(title)
        register(title, id: "row-\(index)-title", name: "Row \(index)", role: "text", tags: ["row"])
        for (slot, action) in [("Share", "square.and.arrow.up"), ("Star", "star"), ("Delete", "trash")].enumerated() {
            let name = "\(action.0) \(index)"
            let button = UIButton(type: .custom)
            button.setBackgroundImage(UIImage(systemName: action.1), for: .normal)
            button.frame = CGRect(x: 270 + CGFloat(slot) * 22, y: 14, width: 16, height: 16)
            button.accessibilityLabel = name
            let id = "row-\(index)-\(action.0.lowercased())"
            button.accessibilityIdentifier = id
            row.addSubview(button)
            register(button, id: id, name: name, role: "button", tags: ["row", "size-16"])
        }
    }

    private func textButton(_ title: String, size: CGFloat, color: UIColor) -> UIButton {
        let button = UIButton(type: .custom)
        button.setTitle(title, for: .normal)
        button.setTitleColor(color, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: size)
        return button
    }

    private func add(_ button: UIButton, id: String, name: String, tags: [String]) {
        button.accessibilityIdentifier = id
        content.addSubview(button)
        register(button, id: id, name: name, role: "button", tags: tags)
    }
}
