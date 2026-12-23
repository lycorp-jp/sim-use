// SPDX-License-Identifier: Apache-2.0
//
//  ReorderScene.swift
//  SimUsePlayground
//
//  Buttons that trade places after the reading. A tool that keeps a
//  coordinate then taps the other button. One pair has the same name and
//  differs only in the identifier, as two "Save" buttons in a form do. The
//  other pair has names and no identifiers.

import UIKit

final class ReorderSceneController: BaselineSceneController {
    private var pairs: [(UIView, UIView)] = []

    init() { super.init(scene: "reorder") }

    override func buildScene() {
        let content = UIView()
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            content.heightAnchor.constraint(equalToConstant: 280),
            content.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            content.widthAnchor.constraint(equalToConstant: 300),
        ])
        func button(_ id: String, _ name: String, x: CGFloat, y: CGFloat, tag: String, identified: Bool = true) -> UIButton {
            let button = UIButton(configuration: .tinted())
            button.setTitle(name, for: .normal)
            button.frame = CGRect(x: x, y: y, width: 120, height: 44)
            button.accessibilityIdentifier = identified ? id : nil
            content.addSubview(button)
            register(button, id: id, name: name, role: "button", tags: [tag])
            return button
        }
        pairs = [
            (button("save-first", "Save", x: 0, y: 20, tag: "same-name"),
             button("save-second", "Save", x: 180, y: 20, tag: "same-name")),
            (button("archive", "Archive", x: 0, y: 100, tag: "no-identifier", identified: false),
             button("delete", "Delete", x: 180, y: 100, tag: "no-identifier", identified: false)),
        ]
        _ = button("keep", "Keep", x: 0, y: 180, tag: "fixed")
        // A tool can move the buttons itself, or the runner does it.
        let trigger = button("reorder", "Reorder", x: 180, y: 180, tag: "fixed")
        trigger.addAction(UIAction { [weak self] _ in self?.reorder() }, for: .touchUpInside)
        onTrigger { [weak self] in self?.reorder() }
    }

    private func reorder() {
        for (one, other) in pairs { swap(&one.frame, &other.frame) }
        publish()
    }
}
