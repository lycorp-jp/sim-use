// SPDX-License-Identifier: Apache-2.0
//
//  ImagesScene.swift
//  SimUsePlayground
//
//  Images with and without a name, alone and deep inside cards. An image that
//  the app does not expose to accessibility is `optional`: a tool that finds
//  it by other means is not wrong, and one that does not has not missed it.

import UIKit

final class ImagesSceneController: BaselineScrollSceneController {
    private static let cardCount = 10

    init(scrolled: Bool) { super.init(scene: "images", scrolled: scrolled) }

    override func buildContent() -> CGFloat {
        var x: CGFloat = 0
        for size in [12, 20, 32, 64] {
            image(
                "named-\(size)", "Photo \(size)", "photo.fill", CGRect(x: x, y: 8, width: CGFloat(size), height: CGFloat(size)),
                in: content, exposure: .named)
            x += CGFloat(size) + 16
        }
        image("plain", "", "cloud.fill", CGRect(x: 200, y: 8, width: 32, height: 32), in: content, exposure: .none)
        image("decorative", "", "moon.fill", CGRect(x: 248, y: 8, width: 32, height: 32), in: content, exposure: .hidden)
        let camera = UIButton(type: .custom)
        camera.frame = CGRect(x: 296, y: 8, width: 32, height: 32)
        camera.setBackgroundImage(UIImage(systemName: "camera.fill"), for: .normal)
        camera.accessibilityLabel = "Take photo"
        camera.accessibilityIdentifier = "image-button"
        content.addSubview(camera)
        register(camera, id: "image-button", name: "Take photo", role: "button", tags: ["image"])

        for index in 0..<Self.cardCount {
            card(index, origin: CGPoint(x: CGFloat(index % 2) * 174, y: 88 + CGFloat(index / 2) * 212))
        }
        return 88 + CGFloat((Self.cardCount + 1) / 2) * 212
    }

    /// A card of a feed. Its views are nested as in an app with a list
    /// framework, and nothing between the scene and the leaves is an element.
    private func card(_ index: Int, origin: CGPoint) {
        var parent = UIView(frame: CGRect(origin: origin, size: CGSize(width: 166, height: 204)))
        parent.backgroundColor = .secondarySystemBackground
        content.addSubview(parent)
        for _ in 0..<5 {
            let wrapper = UIView(frame: parent.bounds)
            parent.addSubview(wrapper)
            parent = wrapper
        }
        // Every second cover has no name, as in the feeds of many apps.
        image(
            "cover-\(index)", "Cover \(index)", "mountain.2.fill", CGRect(x: 0, y: 0, width: 166, height: 120), in: parent,
            exposure: index.isMultiple(of: 2) ? .named : .none, tags: ["card"])
        image(
            "badge-\(index)", "Video \(index)", "play.rectangle.fill", CGRect(x: 140, y: 6, width: 20, height: 20), in: parent,
            exposure: .named, tags: ["card"])
        text("title-\(index)", "Story number \(index)", CGRect(x: 8, y: 128, width: 150, height: 20), size: 14, in: parent)
        image(
            "avatar-\(index)", "", "person.circle.fill", CGRect(x: 8, y: 172, width: 20, height: 20), in: parent,
            exposure: .none, tags: ["card"])
        text("author-\(index)", "Author \(index)", CGRect(x: 32, y: 174, width: 70, height: 16), size: 11, in: parent)
        let like = UIButton(type: .custom)
        like.frame = CGRect(x: 140, y: 174, width: 16, height: 16)
        like.setBackgroundImage(UIImage(systemName: "heart"), for: .normal)
        like.accessibilityLabel = "Like \(index)"
        like.accessibilityIdentifier = "like-\(index)"
        parent.addSubview(like)
        register(like, id: "like-\(index)", name: "Like \(index)", role: "button", tags: ["card"])
    }

    private func text(_ id: String, _ string: String, _ frame: CGRect, size: CGFloat, in parent: UIView) {
        let label = UILabel(frame: frame)
        label.text = string
        label.font = .systemFont(ofSize: size)
        label.accessibilityIdentifier = id
        parent.addSubview(label)
        register(label, id: id, name: string, role: "text", tags: ["card"])
    }

    private enum Exposure {
        /// An element with a label.
        case named
        /// What UIKit does when the app says nothing: not an element.
        case none
        /// Hidden on purpose.
        case hidden
    }

    private func image(
        _ id: String, _ name: String, _ symbol: String, _ frame: CGRect, in parent: UIView, exposure: Exposure,
        tags: [String] = []
    ) {
        let image = UIImageView(image: UIImage(systemName: symbol))
        image.frame = frame
        parent.addSubview(image)
        switch exposure {
        case .named:
            image.isAccessibilityElement = true
            image.accessibilityLabel = name
            image.accessibilityIdentifier = id
            register(image, id: id, name: name, role: "image", tags: tags + ["image"])
        case .none:
            image.accessibilityIdentifier = id
            register(image, id: id, name: "", role: "image", expect: .optional, tags: tags + ["image", "undeclared"])
        case .hidden:
            image.accessibilityElementsHidden = true
            register(image, id: id, name: "", role: "image", expect: .absent, tags: tags + ["image"])
        }
    }
}
