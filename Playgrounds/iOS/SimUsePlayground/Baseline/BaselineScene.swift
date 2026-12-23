// SPDX-License-Identifier: Apache-2.0
//
//  BaselineScene.swift
//  SimUsePlayground
//
//  Base for the scenes of e2e/baseline. A scene writes what it really shows
//  and which touches it really received to files that the runner reads. It
//  takes both from UIKit layout and touch handling, never from accessibility,
//  so the answers do not depend on the interface under test. The file format
//  is in e2e/baseline/README.md.

import notify
import UIKit

enum BaselineExpectation: String, Encodable {
    /// The element must be in the reading.
    case listed
    /// The element is hidden from accessibility on purpose and must not be.
    case absent
    /// Both are correct; the runner reports it but does not score it.
    case optional
}

/// Writes `Documents/baseline/<scene>/truth.json` and `events.jsonl`.
final class BaselineRecorder {
    struct Element: Encodable {
        let id: String
        let name: String
        let role: String
        let frame: [Double]
        /// The drawn part, when it is smaller than `frame`.
        let visible: [Double]?
        let expect: BaselineExpectation
        let tappable: Bool
        let tags: [String]
    }

    private struct Truth: Encodable {
        let schema = 1
        let scene: String
        let unit = "pt"
        let screen: [Double]
        let area: [Double]
        let elements: [Element]
    }

    private struct Event: Encodable {
        let id: String?
        let time: Double
    }

    private let scene: String
    private let directory: URL

    init(scene: String) {
        self.scene = scene
        directory = URL.documentsDirectory.appending(path: "baseline/\(scene)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func publish(screen: CGSize, area: CGRect, elements: [Element]) {
        let truth = Truth(
            scene: scene, screen: [screen.width, screen.height], area: area.values, elements: elements)
        let encoder = JSONEncoder()
        // The runner compares the files to see if the answers changed.
        encoder.outputFormatting = .sortedKeys
        do {
            try encoder.encode(truth).write(to: directory.appending(path: "truth.json"), options: .atomic)
        } catch {
            fatalError("Cannot write the answers of \(scene): \(error)")
        }
    }

    /// Records a touch. `id` is nil when no element of the scene received it.
    func record(id: String?) {
        let event = Event(id: id, time: Date().timeIntervalSince1970)
        guard var line = try? JSONEncoder().encode(event) else { return }
        line.append(0x0A)
        let url = directory.appending(path: "events.jsonl")
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: url)
        }
    }
}

class BaselineSceneController: UIViewController, UIGestureRecognizerDelegate {
    private struct Registration {
        let view: UIView
        let rect: () -> CGRect
        let visible: UIView?
        let id: String
        let name: String
        let role: String
        let expect: BaselineExpectation
        let tappable: Bool
        let tags: [String]
    }

    private let recorder: BaselineRecorder
    private var triggerToken: Int32?
    private var registrations: [Registration] = []

    init(scene: String) {
        recorder = BaselineRecorder(scene: scene)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        recordMisses(in: view)
        buildScene()
    }

    /// False while something that belongs to the scene, such as a sheet or a
    /// keyboard, is not on the screen yet. The answers wait for it.
    var isSettled: Bool { true }

    /// Records the touches on `view` that no control received. A sheet and a
    /// keyboard are outside the view of the scene and need their own call.
    func recordMisses(in view: UIView) {
        let miss = UITapGestureRecognizer(target: self, action: #selector(backgroundTapped))
        miss.cancelsTouchesInView = false
        miss.delegate = self
        view.addGestureRecognizer(miss)
    }

    /// Subclasses add their views here and register the ones to score.
    func buildScene() {}

    /// Adds `view` to the answers. A control also records its own touches.
    /// `visible` is the part of it that is drawn, when that is smaller.
    func register(
        _ view: UIView,
        visible: UIView? = nil,
        id: String,
        name: String,
        role: String,
        on event: UIControl.Event = .touchUpInside,
        expect: BaselineExpectation = .listed,
        tags: [String] = []
    ) {
        let control = view as? UIControl
        control?.addAction(UIAction { [recorder] _ in recorder.record(id: id) }, for: event)
        registrations.append(Registration(
            view: view, rect: { view.bounds }, visible: visible, id: id, name: name, role: role, expect: expect,
            tappable: control != nil, tags: tags))
    }

    /// Adds a part of `view` that has no view of its own, such as a link in a
    /// text. `rect` is in the coordinates of `view`. The scene calls
    /// `recordTouch` when the part receives one.
    func registerPart(
        of view: UIView, rect: @escaping () -> CGRect, visible: UIView? = nil, id: String, name: String, role: String,
        tappable: Bool = true, tags: [String] = []
    ) {
        registrations.append(Registration(
            view: view, rect: rect, visible: visible, id: id, name: name, role: role, expect: .listed,
            tappable: tappable, tags: tags))
    }

    func recordTouch(_ id: String) { recorder.record(id: id) }

    /// Runs `action` when the runner posts the scene's trigger, so that the
    /// screen changes without a touch that the tool under test can notice.
    /// The action must publish the new answers.
    func onTrigger(_ action: @escaping () -> Void) {
        var token: Int32 = 0
        notify_register_dispatch("com.cameroncooke.SimUsePlayground.baseline", &token, .main) { _ in action() }
        triggerToken = token
    }

    deinit {
        if let triggerToken { notify_cancel(triggerToken) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        publish()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Before the first appearance the push transition still moves the view.
        if view.window != nil, transitionCoordinator == nil { publish() }
    }

    func publish() {
        guard isSettled, let screen = view.window?.windowScene?.screen else { return }
        let space = screen.coordinateSpace
        let area = view.convert(view.bounds.inset(by: view.safeAreaInsets), to: space)
        recorder.publish(
            screen: screen.bounds.size,
            area: area,
            elements: registrations.map { item in
                // The window of a keyboard has a screen object of its own, and
                // UIKit does not convert between two of them.
                let space = item.view.window?.screen.coordinateSpace ?? space
                let frame = item.view.convert(item.rect(), to: space)
                let isOffscreen = !area.contains(CGPoint(x: frame.midX, y: frame.midY))
                let shown = item.view.shownPart(of: item.rect())
                let isCut = !isOffscreen && shown != item.rect()
                let isCenterShown = shown.contains(CGPoint(x: item.rect().midX, y: item.rect().midY))
                return BaselineRecorder.Element(
                    id: item.id, name: item.name, role: item.role, frame: frame.values,
                    visible: item.visible.map { $0.convert($0.bounds, to: space).values }
                        ?? (isCut && !shown.isEmpty ? item.view.convert(shown, to: space).values : nil),
                    expect: !isCut || isCenterShown ? item.expect : shown.isEmpty ? .absent : .optional,
                    tappable: item.tappable,
                    tags: item.tags + (isOffscreen ? ["offscreen"] : []) + (isCut ? ["cut"] : []))
            })
    }

    @objc private func backgroundTapped() { recorder.record(id: nil) }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // A switch and a text receive touches in inner views and with their
        // own recognizers. This one would compete with them.
        !sequence(first: touch.view, next: { $0?.superview }).contains { $0 is UIControl || $0 is UITextView }
    }
}

/// Finds children in a hit test that its tree does not have. UIKit's own
/// search does not find children that are not reported.
class BaselineHitTestView: UIView {
    override func accessibilityHitTest(_ point: CGPoint, event: UIEvent?) -> Any? {
        subviews.last { $0.frame.contains(point) } ?? super.accessibilityHitTest(point, event: event)
    }
}

/// A group with no children in the tree, as the tab bar is.
final class BaselineCollapsedView: BaselineHitTestView {
    override var accessibilityContainerType: UIAccessibilityContainerType { get { .semanticGroup } set {} }
    override var accessibilityElements: [Any]? { get { [] } set {} }
}

/// A scene that is taller than the screen, as a column of 340 pt in the
/// middle. `scrolled` opens it at its end, so that the elements that a tool
/// must read were off the screen when the content was laid out.
class BaselineScrollSceneController: BaselineSceneController {
    static let contentWidth: CGFloat = 340

    let content = UIView()
    private let scrollView = UIScrollView()
    private let scrolled: Bool
    private var didScroll = false

    init(scene: String, scrolled: Bool) {
        self.scrolled = scrolled
        super.init(scene: scrolled ? "\(scene)-scrolled" : scene)
    }

    /// Subclasses add views to `content` and return its height.
    func buildContent() -> CGFloat { 0 }

    final override func buildScene() {
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scrollView)
        scrollView.addSubview(content)
        content.frame.size = CGSize(width: Self.contentWidth, height: buildContent())
        scrollView.contentSize.height = content.frame.height
    }

    override func viewDidLayoutSubviews() {
        content.frame.origin.x = ((scrollView.bounds.width - Self.contentWidth) / 2).rounded()
        super.viewDidLayoutSubviews()
    }

    override func viewDidAppear(_ animated: Bool) {
        if scrolled, !didScroll {
            didScroll = true
            let end = scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
            scrollView.contentOffset.y = max(end, -scrollView.adjustedContentInset.top)
        }
        super.viewDidAppear(animated)
    }
}

private extension UIView {
    /// The part of `rect` that the views around this one do not cut off, as a
    /// sheet that is smaller than the screen does with the rest of its list.
    /// The part of a scroll view that is behind a bar is cut off too.
    func shownPart(of rect: CGRect) -> CGRect {
        sequence(first: self, next: \.superview).dropFirst().filter(\.clipsToBounds).reduce(rect) { part, parent in
            let inset = (parent as? UIScrollView)?.adjustedContentInset ?? .zero
            let shown = part.intersection(convert(parent.bounds.inset(by: inset), from: parent))
            return shown.isNull ? .zero : shown
        }
    }
}

private extension CGRect {
    var values: [Double] { [minX, minY, width, height] }
}
