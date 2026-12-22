// SPDX-License-Identifier: Apache-2.0
//
//  SmallIconsScene.swift
//  SimUsePlayground
//
//  Icon buttons from 8 to 44 pt, first as ordinary accessibility elements and
//  then in containers that do not report their children. For those, sim-use
//  has only the hit test, and it samples with fixed limits (container of at
//  least 100x30 pt, gap of at least 60 pt). The containers are on both sides
//  of each limit.

import UIKit

final class SmallIconsSceneController: BaselineSceneController {
    /// Finds children in a hit test that its tree does not have. UIKit's own
    /// search does not find children that are not reported.
    private class HitTestView: UIView {
        override func accessibilityHitTest(_ point: CGPoint, event: UIEvent?) -> Any? {
            subviews.last { $0.frame.contains(point) } ?? super.accessibilityHitTest(point, event: event)
        }
    }

    /// A group with no children in the tree, as the tab bar is.
    private final class CollapsedView: HitTestView {
        override var accessibilityContainerType: UIAccessibilityContainerType { get { .semanticGroup } set {} }
        override var accessibilityElements: [Any]? { get { [] } set {} }
    }

    private static let symbols = ["star.fill", "heart.fill", "bell.fill", "flag.fill", "bolt.fill", "tag.fill"]

    private let content = UIView()
    private var iconCount = 0

    init() { super.init(scene: "small-icons") }

    override func buildScene() {
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            content.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            content.widthAnchor.constraint(equalToConstant: 340),
        ])

        var x: CGFloat = 0
        for size: CGFloat in [8, 10, 12, 16, 20, 24, 32, 44] {
            icon("plain-\(Int(size))", "Plain \(Int(size))", size: size, at: CGPoint(x: x, y: 8), in: content, tags: ["plain"])
            x += size + 16
        }

        for index in 0..<2 {
            padded("padded-\(index)", "Padded \(index)", at: CGPoint(x: 248 + CGFloat(index) * 48, y: 64))
        }

        for row in 0..<2 {
            for column in 0..<12 {
                icon(
                    "dense-\(row)-\(column)", "Dense \(row) \(column)", size: 16,
                    at: CGPoint(x: CGFloat(column) * 20, y: 68 + CGFloat(row) * 20), in: content, tags: ["dense"])
            }
        }

        // Tall and wide enough for the search of an empty container.
        let wide = container("Wide group", CGRect(x: 0, y: 124, width: 340, height: 60))
        for index in 0..<5 {
            icon("wide-\(index)", "Wide \(index)", size: 24, at: CGPoint(x: 20 + CGFloat(index) * 68, y: 18), in: wide, tags: ["collapsed"])
        }

        // Icons smaller than the smallest sampling cell.
        let fine = container("Fine group", CGRect(x: 0, y: 196, width: 340, height: 100))
        for (index, size) in [8, 12, 16, 8, 12, 16].enumerated() {
            icon(
                "fine-\(index)-\(size)", "Fine \(index) \(size)", size: CGFloat(size),
                at: CGPoint(x: 23 + CGFloat(index) * 55, y: index.isMultiple(of: 2) ? 17 : 71), in: fine, tags: ["collapsed"])
        }

        // Lower than the limit for the height, then for the width.
        let low = container("Low group", CGRect(x: 0, y: 308, width: 340, height: 28))
        for index in 0..<5 {
            icon("low-\(index)", "Low \(index)", size: 20, at: CGPoint(x: 20 + CGFloat(index) * 68, y: 4), in: low, tags: ["collapsed", "below-limit"])
        }
        let narrow = container("Narrow group", CGRect(x: 0, y: 348, width: 90, height: 60))
        for index in 0..<2 {
            icon("narrow-\(index)", "Narrow \(index)", size: 24, at: CGPoint(x: 12 + CGFloat(index) * 42, y: 18), in: narrow, tags: ["collapsed", "below-limit"])
        }

        // Two labels in the tree, and an icon in the gap that only a hit test finds.
        gap("gap-wide", y: 420, width: 140)
        gap("gap-narrow", y: 532, width: 48)
    }

    private func gap(_ id: String, y: CGFloat, width: CGFloat) {
        let box = HitTestView(frame: CGRect(x: 0, y: y, width: 340, height: 100))
        box.backgroundColor = .secondarySystemBackground
        content.addSubview(box)
        let side = (340 - width) / 2
        for (index, x) in [0, side + width].enumerated() {
            let label = UILabel(frame: CGRect(x: x, y: 0, width: side, height: 100))
            label.text = "\(id) \(index)"
            label.textAlignment = .center
            label.backgroundColor = .tertiarySystemFill
            label.accessibilityIdentifier = "\(id)-label-\(index)"
            box.addSubview(label)
            register(label, id: "\(id)-label-\(index)", name: "\(id) \(index)", role: "text", tags: ["gap"])
        }
        box.accessibilityElements = box.subviews
        icon(
            "\(id)-icon", "\(id) icon", size: 24, at: CGPoint(x: side + (width - 24) / 2, y: 38), in: box,
            tags: width < 60 ? ["gap", "below-limit"] : ["gap"])
    }

    /// A 12 pt symbol in a button with a 44 pt touch area.
    private func padded(_ id: String, _ name: String, at origin: CGPoint) {
        let button = UIButton(type: .custom)
        button.frame = CGRect(origin: origin, size: CGSize(width: 44, height: 44))
        button.accessibilityLabel = name
        button.accessibilityIdentifier = id
        let symbol = UIImageView(image: UIImage(systemName: "gearshape.fill"))
        symbol.frame = CGRect(x: 16, y: 16, width: 12, height: 12)
        button.addSubview(symbol)
        content.addSubview(button)
        register(button, visible: symbol, id: id, name: name, role: "button", tags: ["padded"])
    }

    private func container(_ name: String, _ frame: CGRect) -> CollapsedView {
        let box = CollapsedView(frame: frame)
        box.backgroundColor = .secondarySystemBackground
        box.accessibilityLabel = name
        content.addSubview(box)
        return box
    }

    private func icon(_ id: String, _ name: String, size: CGFloat, at origin: CGPoint, in parent: UIView, tags: [String]) {
        let button = UIButton(type: .custom)
        button.frame = CGRect(origin: origin, size: CGSize(width: size, height: size))
        let symbol = Self.symbols[iconCount % Self.symbols.count]
        iconCount += 1
        button.setBackgroundImage(UIImage(systemName: symbol), for: .normal)
        button.accessibilityLabel = name
        button.accessibilityIdentifier = id
        parent.addSubview(button)
        register(button, id: id, name: name, role: "button", tags: tags + ["size-\(Int(size))"])
    }
}
