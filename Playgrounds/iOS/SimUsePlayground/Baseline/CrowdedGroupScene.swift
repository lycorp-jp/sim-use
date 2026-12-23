// SPDX-License-Identifier: Apache-2.0
//
//  CrowdedGroupScene.swift
//  SimUsePlayground
//
//  Two containers that do not report their children. The first has far more
//  of them than sim-use has hit tests for one read (300); they are optional.
//  The second has a few large buttons, which a tool finds only when the first
//  container did not use up its search.

import UIKit

final class CrowdedGroupSceneController: BaselineSceneController {
    init() { super.init(scene: "crowded-group") }

    override func buildScene() {
        let content = UIView()
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            content.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            content.widthAnchor.constraint(equalToConstant: 340),
        ])

        let crowd = group("Crowd", CGRect(x: 0, y: 8, width: 340, height: 336), in: content)
        for row in 0..<21 {
            for column in 0..<17 {
                // Tiles that touch, as in a calendar: a hit test between two
                // tiles would find the group and end the search there.
                button(
                    "crowd-\(row)-\(column)", "Tile \(row) \(column)",
                    CGRect(x: column * 20, y: row * 16, width: 20, height: 16), in: crowd, expect: .optional)
            }
        }
        let after = group("After the crowd", CGRect(x: 0, y: 360, width: 340, height: 60), in: content)
        for index in 0..<4 {
            button(
                "after-\(index)", "After \(index)", CGRect(x: 20 + index * 82, y: 8, width: 54, height: 44),
                in: after, expect: .listed)
        }
    }

    private func group(_ name: String, _ frame: CGRect, in parent: UIView) -> UIView {
        let box = BaselineCollapsedView(frame: frame)
        box.backgroundColor = .secondarySystemBackground
        box.accessibilityLabel = name
        parent.addSubview(box)
        return box
    }

    private func button(_ id: String, _ name: String, _ frame: CGRect, in parent: UIView, expect: BaselineExpectation) {
        let button = UIButton(type: .custom)
        button.frame = frame
        button.backgroundColor = .systemTeal
        button.layer.borderWidth = 1
        button.layer.borderColor = UIColor.systemBackground.cgColor
        button.accessibilityLabel = name
        button.accessibilityIdentifier = id
        parent.addSubview(button)
        register(button, id: id, name: name, role: "button", expect: expect, tags: ["collapsed"])
    }
}
