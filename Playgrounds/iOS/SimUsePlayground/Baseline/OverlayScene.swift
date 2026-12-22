// SPDX-License-Identifier: Apache-2.0
//
//  OverlayScene.swift
//  SimUsePlayground
//
//  One overlay at a time above the same list of buttons: sheets, a popover, a
//  menu, an alert and a dialog that the app draws itself. The scene opens the
//  overlay on its own. The buttons behind it cannot receive a touch, so a tool
//  must not offer them.

import UIKit

enum BaselineOverlay: String, CaseIterable {
    case sheet
    case sheetScrolled = "sheet-scrolled"
    case sheetKeyboard = "sheet-keyboard"
    case popover
    case menu
    case alert
    case dialog
    case plainDialog = "plain-dialog"
}

final class OverlaySceneController: BaselineSceneController, UIPopoverPresentationControllerDelegate {
    private static let choices = ["Archive", "Duplicate", "Remove"]

    private let overlay: BaselineOverlay
    private let anchor = UIButton(type: .system)
    private var settled = false

    override var isSettled: Bool { settled }

    init(_ overlay: BaselineOverlay) {
        self.overlay = overlay
        super.init(scene: overlay.rawValue)
    }

    override func buildScene() {
        anchor.setTitle("Open", for: .normal)
        anchor.accessibilityIdentifier = "behind-open"
        view.addSubview(anchor)
        register(anchor, id: "behind-open", name: "Open", role: "button", expect: behind, tags: ["behind"])
        for index in 0..<10 {
            let button = UIButton(type: .system)
            button.setTitle("Behind \(index)", for: .normal)
            button.accessibilityIdentifier = "behind-\(index)"
            button.tag = index + 1
            view.addSubview(button)
            register(button, id: "behind-\(index)", name: "Behind \(index)", role: "button", expect: behind, tags: ["behind"])
        }
    }

    /// An app that draws its own dialog and does not mark it as modal leaves
    /// the buttons behind it in the accessibility tree.
    private var behind: BaselineExpectation { overlay == .plainDialog ? .optional : .absent }

    override func viewDidLayoutSubviews() {
        let top = view.safeAreaInsets.top
        for button in view.subviews.compactMap({ $0 as? UIButton }) {
            button.frame = CGRect(x: 20, y: top + 8 + CGFloat(button.tag) * 48, width: 120, height: 40)
        }
        super.viewDidLayoutSubviews()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !settled else { return }
        open()
    }

    private func open() {
        switch overlay {
        case .sheet, .sheetScrolled, .sheetKeyboard: openSheet()
        case .popover: openPopover()
        case .menu: openMenu()
        case .alert: openAlert()
        case .dialog, .plainDialog: openDialog()
        }
    }

    private func settle() {
        settled = true
        publish()
    }

    // MARK: Sheets

    private func openSheet() {
        let form = FormController(rows: overlay == .sheetKeyboard ? 3 : 30, scrolled: overlay == .sheetScrolled)
        form.title = "New Collection"
        let bar = UINavigationController(rootViewController: form)
        bar.isModalInPresentation = true
        if overlay == .sheetKeyboard, let sheet = bar.sheetPresentationController {
            sheet.detents = [.custom { _ in 386 }]
        }
        form.navigationItem.leftBarButtonItem = barItem("Cancel", .cancel, in: bar)
        form.navigationItem.rightBarButtonItem = barItem("Save", .save, in: bar)
        form.loadViewIfNeeded()
        recordMisses(in: bar.view)
        registerPart(of: bar.view, rect: { [unowned bar] in
            guard let label = bar.navigationBar.labels(["New Collection"]).first else { return .zero }
            return label.convert(label.bounds, to: bar.view)
        }, id: "sheet-title", name: "New Collection", role: "heading", tappable: false, tags: ["sheet", "bar"])
        for (index, button) in form.buttons.enumerated() {
            register(button, id: "sheet-row-\(index)", name: "Option \(index)", role: "button", tags: ["sheet"])
        }
        // Not tappable: a tap on the active field opens a menu over the buttons.
        registerPart(
            of: form.field, rect: { form.field.bounds }, id: "sheet-name", name: "Name", role: "field", tappable: false,
            tags: ["sheet"])
        if overlay == .sheetKeyboard {
            NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.settle() } }
            present(bar, animated: false) { form.field.becomeFirstResponder() }
        } else {
            present(bar, animated: false) { [weak self] in
                form.scrollToEndIfNeeded()
                self?.settle()
            }
        }
    }

    private func barItem(_ name: String, _ item: UIBarButtonItem.SystemItem, in bar: UINavigationController) -> UIBarButtonItem {
        let id = "sheet-\(name.lowercased())"
        let button = UIBarButtonItem(title: name, primaryAction: UIAction(title: name) { [weak self] _ in self?.recordTouch(id) })
        button.accessibilityIdentifier = id
        registerPart(
            of: bar.view, rect: { [unowned bar] in button.frame(in: bar.view) ?? .zero }, id: id, name: name,
            role: "button", tags: ["sheet", "bar"])
        return button
    }

    // MARK: Popover

    private func openPopover() {
        let panel = UIViewController()
        panel.preferredContentSize = CGSize(width: 200, height: 156)
        panel.modalPresentationStyle = .popover
        panel.isModalInPresentation = true
        panel.popoverPresentationController?.sourceItem = anchor
        panel.popoverPresentationController?.delegate = self
        recordMisses(in: panel.view)
        addChoices(to: panel.view, y: 24, tag: "popover")
        present(panel, animated: false) { [weak self] in self?.settle() }
    }

    func adaptivePresentationStyle(
        for controller: UIPresentationController, traitCollection: UITraitCollection
    ) -> UIModalPresentationStyle { .none }

    // MARK: Dialog

    private func openDialog() {
        let dim = UIView(frame: view.bounds)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        dim.accessibilityViewIsModal = overlay == .dialog
        let card = UIView(frame: CGRect(x: 0, y: 0, width: 240, height: 156))
        card.backgroundColor = .systemBackground
        card.center = CGPoint(x: dim.bounds.midX, y: dim.bounds.midY)
        card.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        dim.addSubview(card)
        addChoices(to: card, y: 12, tag: "dialog")
        view.addSubview(dim)
        settle()
    }

    private func addChoices(to parent: UIView, y: CGFloat, tag: String) {
        for (index, name) in Self.choices.enumerated() {
            let button = UIButton(type: .system)
            button.setTitle(name, for: .normal)
            button.frame = CGRect(x: 20, y: y + CGFloat(index) * 44, width: 160, height: 36)
            let id = "\(tag)-\(name.lowercased())"
            button.accessibilityIdentifier = id
            parent.addSubview(button)
            register(button, id: id, name: name, role: "button", tags: [tag])
        }
    }

    // MARK: Menu and alert

    // UIKit draws these two, and a tap on one of their items closes them. The
    // scene opens them again after each tap.

    private func openMenu() {
        anchor.menu = UIMenu(children: Self.choices.map { name in
            UIAction(title: name) { [weak self] _ in self?.choose(name) }
        })
        anchor.showsMenuAsPrimaryAction = true
        anchor.performPrimaryAction()
        registerSystemItems(Self.choices)
    }

    private func openAlert() {
        let alert = UIAlertController(title: "Remove the item?", message: "This cannot be undone.", preferredStyle: .alert)
        for name in Self.choices {
            alert.addAction(UIAlertAction(title: name, style: .default) { [weak self] _ in self?.choose(name) })
        }
        present(alert, animated: false) { [weak self] in self?.registerSystemItems(Self.choices) }
    }

    private func choose(_ name: String) {
        recordTouch("item-\(name.lowercased())")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.open() }
    }

    /// Registers the items when they are on the screen. The rows are private
    /// views, so the scene finds the label of each one and takes the largest
    /// view around it that has no other label of `names`.
    private func registerSystemItems(_ names: [String], attempt: Int = 0) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        let labels = windows.flatMap { $0.labels(names) }
        guard labels.count == names.count else {
            guard attempt < 50 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.registerSystemItems(names, attempt: attempt + 1)
            }
            return
        }
        removeRegistrations(tagged: "system")
        for label in labels {
            let name = label.text ?? ""
            var row: UIView = label
            while let parent = row.superview, parent.labels(names).count == 1 { row = parent }
            registerPart(
                of: row, rect: { [unowned row] in row.bounds }, visible: label, id: "item-\(name.lowercased())", name: name,
                role: "button", tags: ["system"])
        }
        // The rows still move while the overlay opens.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.settle() }
    }
}

/// The content of a sheet: an optional text field and a list of buttons.
private final class FormController: UIViewController {
    let field = UITextField()
    let buttons: [UIButton]
    private let scrollView = UIScrollView()
    private let scrolled: Bool

    init(rows: Int, scrolled: Bool) {
        self.scrolled = scrolled
        buttons = (0..<rows).map { index in
            let button = UIButton(type: .system)
            button.setTitle("Option \(index)", for: .normal)
            button.accessibilityIdentifier = "sheet-row-\(index)"
            return button
        }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scrollView)
        field.borderStyle = .roundedRect
        field.accessibilityLabel = "Name"
        field.accessibilityIdentifier = "sheet-name"
        field.frame = CGRect(x: 20, y: 12, width: 240, height: 36)
        scrollView.addSubview(field)
        for (index, button) in buttons.enumerated() {
            button.frame = CGRect(x: 20, y: 60 + CGFloat(index) * 44, width: 120, height: 36)
            scrollView.addSubview(button)
        }
        scrollView.contentSize.height = 60 + CGFloat(buttons.count) * 44
    }

    func scrollToEndIfNeeded() {
        guard scrolled else { return }
        view.layoutIfNeeded()
        scrollView.contentOffset.y =
            scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
    }
}

private extension UIView {
    /// The visible labels in this view that show one of `texts`.
    func labels(_ texts: [String]) -> [UILabel] {
        guard !isHidden, alpha > 0 else { return [] }
        if let label = self as? UILabel, let text = label.text, texts.contains(text) { return [label] }
        return subviews.flatMap { $0.labels(texts) }
    }
}
