// SPDX-License-Identifier: Apache-2.0
//
//  KeypadScene.swift
//  SimUsePlayground
//
//  A text field with a keypad of its own (`inputView`), and a few buttons of
//  the app above it. UIKit puts the keypad in the window of the keyboard,
//  which is not the window of the app.

import UIKit

final class KeypadSceneController: BaselineSceneController {
    private let field = UITextField()
    private var settled = false

    override var isSettled: Bool { settled }

    init() { super.init(scene: "keypad") }

    override func buildScene() {
        field.borderStyle = .roundedRect
        field.accessibilityIdentifier = "amount"
        field.accessibilityLabel = "Amount"
        let keypad = KeypadView()
        field.inputView = keypad
        recordMisses(in: keypad)
        view.addSubview(field)
        // Not tappable: a tap on the active field opens a menu over the buttons.
        registerPart(
            of: field, rect: { [unowned field] in field.bounds }, id: "amount", name: "Amount", role: "field",
            tappable: false, tags: ["app"])
        for (index, name) in ["Add", "Subtract", "Reset"].enumerated() {
            let button = UIButton(type: .system)
            button.setTitle(name, for: .normal)
            button.accessibilityIdentifier = "app-\(name.lowercased())"
            button.tag = index
            view.addSubview(button)
            register(button, id: "app-\(name.lowercased())", name: name, role: "button", tags: ["app"])
        }
        for key in keypad.keys {
            let title = key.title(for: .normal) ?? ""
            register(key, id: "key-\(title)", name: title, role: "button", tags: ["key"])
        }
        NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settled = true
                self?.publish()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        let top = view.safeAreaInsets.top
        let left = view.safeAreaInsets.left + 20
        field.frame = CGRect(x: left, y: top + 8, width: 200, height: 36)
        for button in view.subviews.compactMap({ $0 as? UIButton }) {
            button.frame = CGRect(x: left + CGFloat(button.tag) * 90, y: top + 52, width: 80, height: 32)
        }
        super.viewDidLayoutSubviews()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        field.becomeFirstResponder()
    }
}

private final class KeypadView: UIInputView {
    let keys: [UIButton]

    init() {
        keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "00", "0", "Done"].map { title in
            let key = UIButton(type: .system)
            key.setTitle(title, for: .normal)
            key.accessibilityIdentifier = "key-\(title)"
            key.backgroundColor = .systemBackground
            return key
        }
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 180), inputViewStyle: .keyboard)
        keys.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = (bounds.width - safeAreaInsets.left - safeAreaInsets.right) / 3
        for (index, key) in keys.enumerated() {
            key.frame = CGRect(
                x: safeAreaInsets.left + CGFloat(index % 3) * width + 4, y: CGFloat(index / 3) * 40 + 4,
                width: width - 8, height: 32)
        }
    }
}
